import Foundation

/// Recomputes derived data off the main actor and applies only the newest result.
///
/// Each `schedule` call supersedes the previous one: the earlier task is cancelled, and a
/// result that still arrives for it is dropped. With a debounce, a burst of calls runs the
/// computation once, for the last call. `runNow` computes without the debounce and returns
/// once its result is applied.
@MainActor
final class DebouncedRecalculator {
    private let debounceNanoseconds: UInt64
    private let priority: TaskPriority
    private var task: Task<Void, Never>?
    private var generation = 0
    /// The newest request whose result was applied, or that `cancel` dropped: a `runNow` result
    /// older than it is dropped.
    private var settledGeneration = 0

    init(debounceNanoseconds: UInt64 = 0, priority: TaskPriority) {
        self.debounceNanoseconds = debounceNanoseconds
        self.priority = priority
    }

    /// - Parameters:
    ///   - snapshot: Reads the inputs on the main actor, once the debounce has elapsed.
    ///   - compute: Derives the output from the inputs in a detached task.
    ///   - apply: Stores the output on the main actor, unless a newer request was made meanwhile.
    func schedule<Input: Sendable, Output: Sendable>(
        snapshot: @escaping @MainActor () -> Input,
        compute: @escaping @Sendable (Input) -> Output,
        apply: @escaping @MainActor (Output) -> Void
    ) {
        generation += 1
        let generation = generation
        let debounceNanoseconds = debounceNanoseconds
        let priority = priority

        task?.cancel()
        task = Task(priority: priority) {
            if debounceNanoseconds > 0 {
                do {
                    try await Task.sleep(nanoseconds: debounceNanoseconds)
                } catch {
                    return
                }
            }

            guard !Task.isCancelled else { return }

            let input = snapshot()
            let output = await Task.detached(priority: priority) {
                compute(input)
            }.value

            guard !Task.isCancelled, generation == self.generation else { return }
            self.task = nil
            self.settledGeneration = generation
            apply(output)
        }
    }

    /// Computes at once, without the debounce, and returns once the result is applied, for a caller
    /// that reads the output next. It supersedes a pending request, as `schedule` does. A request
    /// made while it computes still runs and lands after it; only when that newer result, or a
    /// `cancel`, came first is this result dropped.
    func runNow<Input: Sendable, Output: Sendable>(
        snapshot: @MainActor () -> Input,
        compute: @escaping @Sendable (Input) -> Output,
        apply: @MainActor (Output) -> Void
    ) async {
        generation += 1
        let generation = generation
        task?.cancel()
        task = nil

        let input = snapshot()
        let output = await Task.detached(priority: priority) {
            compute(input)
        }.value

        guard generation > settledGeneration else { return }
        settledGeneration = generation
        apply(output)
    }

    /// Cancels the pending computation and drops its result.
    func cancel() {
        generation += 1
        settledGeneration = generation
        task?.cancel()
        task = nil
    }
}
