import Foundation

/// Remembers which engines failed and how fast they answer. In memory only, nothing about queries is kept.
actor EngineStatus {
    static let shared = EngineStatus()

    struct Stats: Sendable {
        var sent = 0, successful = 0
        var results = 0
        var score = 0.0
        var times: [Double] = []
        var errors: [String: Int] = [:]

        func percentile(_ p: Double) -> Double? {
            times.isEmpty ? nil : times.sorted()[min(times.count - 1, Int(Double(times.count) * p))]
        }
        var reliability: Int? { sent == 0 ? nil : max(0, 100 - 100 * errors.values.reduce(0, +) / sent) }
    }

    private(set) var stats: [String: Stats] = [:]
    private var suspended: [String: (until: Date, reason: String)] = [:]
    /// Failures in a row by host
    private var failures: [String: Int] = [:]
    private var budgets: [String: (left: Double, at: Date)] = [:]

    /// Whether any engine has answered since the launch.
    var hasAnswer: Bool { stats.values.contains { $0.successful > 0 } }

    /// Asks for permission to send a request. Returns the reason if the engine has to be left alone.
    ///
    /// Search engines block clients that ask too often. A host gets 20 requests at once and then one every 2 seconds,
    /// more than a person needs, but it stops scripts and loops.
    func refusal(_ engine: Engine, now: Date = .now) -> String? {
        if let pause = suspended[engine.host], pause.until > now { return pause.reason }
        let last = budgets[engine.host] ?? (20, now)
        let left = min(20, last.left + now.timeIntervalSince(last.at) / 2)
        budgets[engine.host] = (left >= 1 ? left - 1 : left, now)
        return left >= 1 ? nil : "too many searches"
    }

    private var suggestionPauses: [String: Date] = [:]

    func allowsSuggestions(_ host: String, now: Date = .now) -> Bool {
        (suspended[host]?.until ?? .distantPast) <= now && (suggestionPauses[host] ?? .distantPast) <= now
    }

    func suggestionsFailed(_ host: String, _ error: EngineError, now: Date = .now) {
        guard let seconds = error.suspension else { return }
        suggestionPauses[host] = max(suggestionPauses[host] ?? now, now + seconds)
    }

    func sent(_ engine: Engine) { stats[engine.name, default: Stats()].sent += 1 }

    func succeeded(_ engine: Engine, time: Double, results: Int, now: Date = .now) {
        // another engine of a paused host may still have been on its way
        if suspended[engine.host].map({ $0.until <= now }) ?? true { failures[engine.host] = nil }
        stats[engine.name, default: Stats()].successful += 1
        stats[engine.name]!.results += results
        stats[engine.name]!.times = (stats[engine.name]!.times + [time]).suffix(200)
    }

    /// Pauses a failing engine, twice as long each time it fails again.
    func failed(_ engine: Engine, _ error: EngineError, now: Date = .now) {
        stats[engine.name, default: Stats()].errors[error.message, default: 0] += 1
        guard let seconds = error.suspension, seconds > 0 else { return }
        let running = suspended[engine.host].flatMap { $0.until > now ? $0.until : nil }
        if running == nil { failures[engine.host, default: 0] += 1 }
        let longest = max(seconds, seconds < 60 ? 120 : 3600)
        let pause = now + min(longest, seconds * pow(2, Double(failures[engine.host, default: 1] - 1)))
        if pause > running ?? now { suspended[engine.host] = (pause, error.message) }
    }

    func add(scores: [SearchResult]) {
        for result in scores { for name in result.engines { stats[name, default: Stats()].score += result.score } }
    }
}

/// Asks all selected engines at the same time and collects what arrives before the timeout (port of searx/search).
enum Search {
    enum Outcome: Sendable { case success(EngineOutput, Double, cached: Bool), failure(EngineError), suspended(String) }
    /// Tells what a search is doing.
    enum Step: Sendable { case asking([String]), answered(String, Outcome) }

    static func run(_ query: SearchQuery, plugins: Set<String>, client: PluginContext, report: (Step) -> Void = { _ in }) async -> ResultContainer {
        var container = ResultContainer()
        if let bang = query.externalBang, let url = ExternalBangs.url(bang, query: query.query) {
            container.redirect = url
            return container
        }
        async let pluginAnswers = Plugins.answers(query, enabled: plugins, context: client)
        let answers = Answerers.ask(query.query)
        if answers.isEmpty { await askEngines(query, plugins: plugins, report: report, into: &container) } else { container.add(answers: answers) }
        container.add(answers: await pluginAnswers)
        return container
    }

    private static func askEngines(_ query: SearchQuery, plugins: Set<String>, report: (Step) -> Void, into container: inout ResultContainer) async {
        let engines = query.engines.compactMap { ref in EngineRegistry.byName[ref.name].map { ($0, ref.category) } }.filter { engine, _ in
            (query.pageno == 1 || engine.paging) && (engine.maxPage == 0 || query.pageno <= engine.maxPage)
                && (query.timeRange == nil || engine.timeRange) && engine.accepts?(query.query) != false
        }
        guard !query.query.isEmpty else { return }
        guard !engines.isEmpty else { return container.noEngineFits = true }
        report(.asking(engines.map(\.0.name)))

        let outcomes = await withTaskGroup(of: (Int, Outcome).self) { group in
            for (index, (engine, category)) in engines.enumerated() {
                var request = EngineRequest(query: query.query, pageno: query.pageno, timeRange: query.timeRange, safesearch: query.safesearch,
                                            locale: query.locale, category: category, engineData: query.engineData[engine.name] ?? [:])
                request.http.acceptLanguage = request.acceptLanguage
                let timeout = min(engine.timeout, query.timeout ?? engine.timeout)
                group.addTask { [request] in (index, await ask(engine, request, timeout: timeout)) }
            }
            var all: [(Int, Outcome)] = []
            for await outcome in group {
                all.append(outcome)
                report(.answered(engines[outcome.0].0.name, outcome.1))
            }
            return all.sorted { $0.0 < $1.0 }
        }

        let cleaner = plugins.contains("tracker_url_remover") ? await TrackerPatterns.shared.rules : []
        for (index, outcome) in outcomes {
            let engine = engines[index].0
            switch outcome {
            case .success(var output, let time, _):
                if !cleaner.isEmpty { for i in output.results.indices { TrackerPatterns.clean(&output.results[i], cleaner) } }
                container.extend(engine, output)
                container.timings.append((engine.name, time))
            case .failure(let error): container.unresponsive.append((engine.name, error.message))
            case .suspended(let reason): container.unresponsive.append((engine.name, "Suspended: " + reason))
            }
        }
        container.unresponsive.sort { $0.engine < $1.engine }
        await EngineStatus.shared.add(scores: container.ordered())
    }

    static func ask(_ engine: Engine, _ request: EngineRequest, timeout: Double) async -> Outcome {
        await ResultCache.shared.answer(engine, request, timeout: timeout) {
            await fetch(engine, request, timeout: timeout)
        }
    }

    private static func fetch(_ engine: Engine, _ request: EngineRequest, timeout: Double) async -> Outcome {
        let start = ContinuousClock.now
        if let reason = await EngineStatus.shared.refusal(engine) { return .suspended(reason) }
        await EngineStatus.shared.sent(engine)
        do {
            let output = try await withThrowingTaskGroup(of: EngineOutput.self) { group in
                group.addTask { try await engine.search(request) }
                group.addTask {
                    try await Task.sleep(for: .seconds(timeout))
                    // On a new installation iOS holds back the first connections for more than 3 seconds.
                    if await !EngineStatus.shared.hasAnswer { try await Task.sleep(for: .seconds(3)) }
                    throw EngineError.timeout
                }
                defer { group.cancelAll() }
                return try await group.next()!
            }
            let time = (ContinuousClock.now - start) / .seconds(1)
            await EngineStatus.shared.succeeded(engine, time: time, results: output.results.count)
            await ResultCache.shared.set(engine, request, output)
            return .success(output, time, cached: false)
        } catch {
            let error = EngineError(error)
            await EngineStatus.shared.failed(engine, error)
            return .failure(error)
        }
    }
}
