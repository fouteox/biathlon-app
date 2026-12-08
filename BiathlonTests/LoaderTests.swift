import Testing

@testable import Biathlon

struct LoaderTests {
    struct Failure: Error {}

    @Test func aLoadShowsWhatItFetched() async {
        let loader = Loader<Int>()
        #expect(await loader.load { 1 })
        #expect(loader.state.value == 1)
    }

    /// A pull to refresh started before the input changed ends after the new input's load: it
    /// keeps the new value, and a failure of it shows no error.
    @Test func aStaleLoadChangesNothing() async {
        let loader = Loader<Int>()
        await loader.load { 2 }
        #expect(await !loader.load({ 1 }, unless: { true }))
        #expect(loader.state.value == 2)

        loader.reset()
        #expect(await !loader.load({ throw Failure() }, unless: { true }))
        guard case .loading = loader.state else {
            Issue.record("Expected the loading state, got \(loader.state)")
            return
        }
    }
}
