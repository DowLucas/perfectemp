import Combine
import Foundation
import Observation
import PerfecTempEngine

@Observable
@MainActor
final class CookViewModel {
    // MARK: - Public state

    private(set) var frame: CookFrame?

    // MARK: - Private

    let engine: CookEngine
    private let session: ProbeSession
    private var cancellable: AnyCancellable?

    // MARK: - Init

    init(session: ProbeSession, config: CookConfig) {
        self.session = session
        self.engine = CookEngine(config: config)
        subscribe()
    }

    // MARK: - API

    func stop() {
        cancellable?.cancel()
        cancellable = nil
    }

    // MARK: - Private

    private func subscribe() {
        cancellable = session.temperaturePublisher
            .receive(on: DispatchQueue.main)
            .sink { [weak self] tS, tempC in
                guard let self else { return }
                let result = self.engine.ingest(tS: tS, probeC: tempC)
                self.frame = result
            }
    }
}
