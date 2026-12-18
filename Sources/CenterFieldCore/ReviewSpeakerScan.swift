#if STUDIO_QA
    import Foundation

    // Exercise the native confirmation flow in a silent, isolated app.
    // The acoustic benchmark uses generated audio in SpeakerRecognitionTests.
    extension RoomScan {
        public static func fixture(_ room: ListeningRoom, input: InputDevice, channel: Int,
                                   swapped: Bool) throws -> Self {
            var returns = [SpeakerAddress: SpeakerTiming]()
            var profiles = [SpeakerAddress: ReflectionProfile]()
            for (i, speaker) in room.speakers.enumerated() {
                let index = swapped && i < 2 ? 1 - i : i
                var energy = Data(repeating: 0, count: ReflectionProfile.count)
                let position = (index * 9) % (energy.count - 6)
                energy[position] = 182
                energy[position + 4] = 119
                if speaker.role != .lfe { profiles[speaker.address] = .init(energy: energy) }
                let ms = (i < 6 ? 41.5 : 1890) + Double(index) * 0.35
                returns[speaker.address] = .init(basis: .microphone, arrivalMS: ms,
                                                 levelDB: -48 - Double(index) * 0.4, confidence: 0.99)
            }
            let subs = Set(room.speakers.filter { $0.role == .lfe }.map(\.address))
            return try .init(timing: .init(arrivals: returns, subwoofers: subs),
                             microphone: identifier(input, channel: channel), profiles: profiles)
        }
    }
#endif
