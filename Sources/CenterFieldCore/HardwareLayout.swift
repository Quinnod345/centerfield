import AudioToolbox
import CoreAudio

/// HAL reports either explicit channel descriptions, a standard layout tag
/// or a channel bitmap. Expand compact layouts before assigning speaker roles.
enum HardwareLayout {
    private static let offset = MemoryLayout<AudioChannelLayout>.offset(of: \.mChannelDescriptions)!
    private static let stride = MemoryLayout<AudioChannelDescription>.stride

    static func read(_ id: AudioObjectID, count: Int, input: Bool = false) -> SpeakerChannelMap? {
        let scope = input ? kAudioObjectPropertyScopeInput : kAudioObjectPropertyScopeOutput
        var address = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyPreferredChannelLayout,
                                                 mScope: scope, mElement: 0)
        var size: UInt32 = 0
        if AudioObjectGetPropertyDataSize(id, &address, 0, nil, &size) == noErr,
           size >= offset, size <= 65536 {
            let raw = UnsafeMutableRawPointer.allocate(byteCount: Int(size), alignment: MemoryLayout<AudioChannelLayout>.alignment)
            defer { raw.deallocate() }
            if AudioObjectGetPropertyData(id, &address, 0, nil, &size, raw) == noErr,
               let map = decode(raw, size: Int(size), count: count) { return map }
        }
        let pair = AirPlay.words(id, kAudioDevicePropertyPreferredChannelsForStereo, scope: scope)
        if pair.count == 2, count == 2, Set(pair) == [1, 2] {
            var map = SpeakerChannelMap.unassigned(2)
            map.left = Int(pair[0]) - 1
            map.right = Int(pair[1]) - 1
            return map
        }
        return nil
    }

    static func expand(tag: AudioChannelLayoutTag, bitmap: AudioChannelBitmap = [], count: Int) -> SpeakerChannelMap? {
        let useBitmap = tag == kAudioChannelLayoutTag_UseChannelBitmap
        let selector = useBitmap ? kAudioFormatProperty_ChannelLayoutForBitmap : kAudioFormatProperty_ChannelLayoutForTag
        var value = useBitmap ? bitmap.rawValue : tag
        var size: UInt32 = 0
        guard AudioFormatGetPropertyInfo(selector, 4, &value, &size) == noErr, size >= offset, size <= 65_536 else { return nil }
        let raw = UnsafeMutableRawPointer.allocate(byteCount: Int(size), alignment: MemoryLayout<AudioChannelLayout>.alignment)
        defer { raw.deallocate() }
        guard AudioFormatGetProperty(selector, 4, &value, &size, raw) == noErr else { return nil }
        return decode(raw, size: Int(size), count: count, expanded: true)
    }

    private static func decode(_ bytes: UnsafeRawPointer, size: Int, count: Int, expanded: Bool = false) -> SpeakerChannelMap? {
        guard size >= offset else { return nil }
        let tag = bytes.load(as: UInt32.self)
        // AudioFormatGetProperty retains the tag alongside the descriptions.
        if !expanded, tag != kAudioChannelLayoutTag_UseChannelDescriptions {
            return expand(tag: tag, bitmap: .init(rawValue: bytes.load(fromByteOffset: 4, as: UInt32.self)), count: count)
        }
        let n = Int(bytes.load(fromByteOffset: 8, as: UInt32.self))
        guard n == count, n > 0, n <= (size - offset) / stride else { return nil }
        let elements = bytes.advanced(by: offset).assumingMemoryBound(to: AudioChannelDescription.self)
        return fromLabels((0..<n).map { elements[$0].mChannelLabel })
    }

    static func fromLabels(_ labels: [AudioChannelLabel]) -> SpeakerChannelMap? {
        let hasSides = labels.contains(kAudioChannelLabel_LeftSurroundDirect) ||
                       labels.contains(kAudioChannelLabel_LeftSideSurround)
        let hasRear = labels.contains(kAudioChannelLabel_RearSurroundLeft) ||
                      labels.contains(kAudioChannelLabel_LeftBackSurround)
        var map = SpeakerChannelMap.unassigned(labels.count)
        for (index, label) in labels.enumerated() {
            let role: SpeakerChannelRole
            switch label {
            case kAudioChannelLabel_Left: role = .left
            case kAudioChannelLabel_Right: role = .right
            case kAudioChannelLabel_Center: role = .center
            case kAudioChannelLabel_LFEScreen: role = .lfe
            case kAudioChannelLabel_LeftSurround: role = hasSides && !hasRear ? .rearLeft : .leftSurround
            case kAudioChannelLabel_RightSurround: role = hasSides && !hasRear ? .rearRight : .rightSurround
            case kAudioChannelLabel_LeftSurroundDirect, kAudioChannelLabel_LeftSideSurround: role = .leftSurround
            case kAudioChannelLabel_RightSurroundDirect, kAudioChannelLabel_RightSideSurround: role = .rightSurround
            case kAudioChannelLabel_RearSurroundLeft, kAudioChannelLabel_LeftBackSurround: role = .rearLeft
            case kAudioChannelLabel_RearSurroundRight, kAudioChannelLabel_RightBackSurround: role = .rearRight
            case kAudioChannelLabel_VerticalHeightLeft, kAudioChannelLabel_LeftTopMiddle: role = .heightLeft
            case kAudioChannelLabel_VerticalHeightRight, kAudioChannelLabel_RightTopMiddle: role = .heightRight
            case kAudioChannelLabel_TopBackLeft, kAudioChannelLabel_LeftTopRear: role = .backHeightLeft
            case kAudioChannelLabel_TopBackRight, kAudioChannelLabel_RightTopRear: role = .backHeightRight
            case kAudioChannelLabel_LeftWide, kAudioChannelLabel_LeftCenter: role = .wideLeft
            case kAudioChannelLabel_RightWide, kAudioChannelLabel_RightCenter: role = .wideRight
            default: continue
            }
            guard map[role] == nil else { return nil }
            map[role] = index
        }
        guard !map.roles.isEmpty else { return nil }
        if labels.count == 2 && (map.left != nil || map.right != nil) {
            return map.resolvingUnlabelledChannels
        }
        return map
    }
}
