#if DEBUG
    extension SampleRaceRun {
        /// Which draw of the sample's races is made: 0, the one every run makes, unless the lab binds
        /// another around a race's making, to check on several races what it tunes on one.
        @TaskLocal public static var seed: UInt64 = 0
    }
#endif
