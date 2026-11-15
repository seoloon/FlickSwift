import Foundation

// Subset of the Jellyfin OpenAPI schema we consume. Unknown fields are
// ignored; every field is optional unless the server always sends it, so a
// newer/older server never breaks decoding. Port of `dto.rs` (catalogue and
// authentication part: playback and admin DTOs arrive with their chantiers).
//
// Keys are spelled out: a key-decoding strategy would also rewrite the keys
// of the `ImageTags`-style dictionaries.

/// `GET /System/Info/Public`: what a server tells anyone who asks.
public struct PublicSystemInfo: Decodable, Sendable {
    public var serverName: String?
    public var version: String?
    public var id: String
    public var productName: String?

    enum CodingKeys: String, CodingKey { case serverName = "ServerName", version = "Version", id = "Id", productName = "ProductName" }
}

struct AuthenticationResult: Decodable, Sendable {
    var user: UserDto
    var accessToken: String
    var serverId: String

    enum CodingKeys: String, CodingKey { case user = "User", accessToken = "AccessToken", serverId = "ServerId" }
}

struct UserDto: Decodable, Sendable {
    var id: String
    var name: String
    var policy: UserPolicy?
    var lastActivityDate: String?

    enum CodingKeys: String, CodingKey { case id = "Id", name = "Name", policy = "Policy", lastActivityDate = "LastActivityDate" }
}

struct UserPolicy: Decodable, Sendable {
    var isAdministrator: Bool
    var isDisabled: Bool

    enum CodingKeys: String, CodingKey { case isAdministrator = "IsAdministrator", isDisabled = "IsDisabled" }

    init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        isAdministrator = try c.decodeIfPresent(Bool.self, forKey: .isAdministrator) ?? false
        isDisabled = try c.decodeIfPresent(Bool.self, forKey: .isDisabled) ?? false
    }
}

/// `GET /Users/Public`: users shown on the server's sign-in screen.
struct PublicUserDto: Decodable, Sendable {
    var id: String
    var name: String
    var primaryImageTag: String?
    var hasPassword: Bool

    enum CodingKeys: String, CodingKey { case id = "Id", name = "Name", primaryImageTag = "PrimaryImageTag", hasPassword = "HasPassword" }

    init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        primaryImageTag = try c.decodeIfPresent(String.self, forKey: .primaryImageTag)
        hasPassword = try c.decodeIfPresent(Bool.self, forKey: .hasPassword) ?? false
    }
}

struct QueryResult<T: Decodable & Sendable>: Decodable, Sendable {
    var items: [T]
    var totalRecordCount: Int?
    var startIndex: Int?

    enum CodingKeys: String, CodingKey { case items = "Items", totalRecordCount = "TotalRecordCount", startIndex = "StartIndex" }

    init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        items = try c.decodeIfPresent([T].self, forKey: .items) ?? []
        totalRecordCount = try c.decodeIfPresent(Int.self, forKey: .totalRecordCount)
        startIndex = try c.decodeIfPresent(Int.self, forKey: .startIndex)
    }
}

struct UserItemData: Decodable, Sendable {
    var played: Bool
    var playCount: Int
    var playbackPositionTicks: Int
    var isFavorite: Bool
    var lastPlayedDate: String?
    var unplayedItemCount: Int?

    enum CodingKeys: String, CodingKey {
        case played = "Played", playCount = "PlayCount", playbackPositionTicks = "PlaybackPositionTicks"
        case isFavorite = "IsFavorite", lastPlayedDate = "LastPlayedDate", unplayedItemCount = "UnplayedItemCount"
    }

    init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        played = try c.decodeIfPresent(Bool.self, forKey: .played) ?? false
        playCount = try c.decodeIfPresent(Int.self, forKey: .playCount) ?? 0
        playbackPositionTicks = try c.decodeIfPresent(Int.self, forKey: .playbackPositionTicks) ?? 0
        isFavorite = try c.decodeIfPresent(Bool.self, forKey: .isFavorite) ?? false
        lastPlayedDate = try c.decodeIfPresent(String.self, forKey: .lastPlayedDate)
        unplayedItemCount = try c.decodeIfPresent(Int.self, forKey: .unplayedItemCount)
    }
}

struct PersonDto: Decodable, Sendable {
    var id: String
    var name: String
    var role: String?
    var type: String?
    var primaryImageTag: String?

    enum CodingKeys: String, CodingKey { case id = "Id", name = "Name", role = "Role", type = "Type", primaryImageTag = "PrimaryImageTag" }
}

struct NameIdPair: Decodable, Sendable {
    var name: String

    enum CodingKeys: String, CodingKey { case name = "Name" }
}

struct BaseItemDto: Decodable, Sendable {
    var id: String
    var name: String?
    var originalTitle: String?
    var sortName: String?
    var type: String
    var collectionType: String?
    var overview: String?
    var taglines: [String]
    var productionYear: Int?
    var premiereDate: String?
    /// A person's death date.
    var endDate: String?
    /// A person's birthplace (first entry).
    var productionLocations: [String]
    var dateCreated: String?
    var runTimeTicks: Int?
    var officialRating: String?
    var communityRating: Double?
    var criticRating: Double?
    var genres: [String]
    var studios: [NameIdPair]
    var people: [PersonDto]
    var providerIds: [String: String]
    var userData: UserItemData?
    var childCount: Int?
    var recursiveItemCount: Int?

    // Series/season/episode placement
    var seriesId: String?
    var seriesName: String?
    var seasonId: String?
    var parentIndexNumber: Int?
    var indexNumber: Int?
    var indexNumberEnd: Int?

    // Images
    var imageTags: [String: String]
    var backdropImageTags: [String]
    var seriesPrimaryImageTag: String?
    var parentBackdropItemId: String?
    var parentBackdropImageTags: [String]
    var parentThumbItemId: String?
    var parentThumbImageTag: String?
    var parentLogoItemId: String?
    var parentLogoImageTag: String?
    var imageBlurHashes: [String: [String: String]]

    var mediaSources: [MediaSourceInfo]

    enum CodingKeys: String, CodingKey {
        case id = "Id", name = "Name", originalTitle = "OriginalTitle", sortName = "SortName", type = "Type"
        case collectionType = "CollectionType", overview = "Overview", taglines = "Taglines"
        case productionYear = "ProductionYear", premiereDate = "PremiereDate", endDate = "EndDate"
        case productionLocations = "ProductionLocations", dateCreated = "DateCreated", runTimeTicks = "RunTimeTicks"
        case officialRating = "OfficialRating", communityRating = "CommunityRating", criticRating = "CriticRating"
        case genres = "Genres", studios = "Studios", people = "People", providerIds = "ProviderIds"
        case userData = "UserData", childCount = "ChildCount", recursiveItemCount = "RecursiveItemCount"
        case seriesId = "SeriesId", seriesName = "SeriesName", seasonId = "SeasonId"
        case parentIndexNumber = "ParentIndexNumber", indexNumber = "IndexNumber", indexNumberEnd = "IndexNumberEnd"
        case imageTags = "ImageTags", backdropImageTags = "BackdropImageTags", seriesPrimaryImageTag = "SeriesPrimaryImageTag"
        case parentBackdropItemId = "ParentBackdropItemId", parentBackdropImageTags = "ParentBackdropImageTags"
        case parentThumbItemId = "ParentThumbItemId", parentThumbImageTag = "ParentThumbImageTag"
        case parentLogoItemId = "ParentLogoItemId", parentLogoImageTag = "ParentLogoImageTag"
        case imageBlurHashes = "ImageBlurHashes", mediaSources = "MediaSources"
    }

    init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        name = try c.decodeIfPresent(String.self, forKey: .name)
        originalTitle = try c.decodeIfPresent(String.self, forKey: .originalTitle)
        sortName = try c.decodeIfPresent(String.self, forKey: .sortName)
        type = try c.decode(String.self, forKey: .type)
        collectionType = try c.decodeIfPresent(String.self, forKey: .collectionType)
        overview = try c.decodeIfPresent(String.self, forKey: .overview)
        taglines = try c.decodeIfPresent([String].self, forKey: .taglines) ?? []
        productionYear = try c.decodeIfPresent(Int.self, forKey: .productionYear)
        premiereDate = try c.decodeIfPresent(String.self, forKey: .premiereDate)
        endDate = try c.decodeIfPresent(String.self, forKey: .endDate)
        productionLocations = try c.decodeIfPresent([String].self, forKey: .productionLocations) ?? []
        dateCreated = try c.decodeIfPresent(String.self, forKey: .dateCreated)
        runTimeTicks = try c.decodeIfPresent(Int.self, forKey: .runTimeTicks)
        officialRating = try c.decodeIfPresent(String.self, forKey: .officialRating)
        communityRating = try c.decodeIfPresent(Double.self, forKey: .communityRating)
        criticRating = try c.decodeIfPresent(Double.self, forKey: .criticRating)
        genres = try c.decodeIfPresent([String].self, forKey: .genres) ?? []
        studios = try c.decodeIfPresent([NameIdPair].self, forKey: .studios) ?? []
        people = try c.decodeIfPresent([PersonDto].self, forKey: .people) ?? []
        providerIds = try c.decodeIfPresent([String: String].self, forKey: .providerIds) ?? [:]
        userData = try c.decodeIfPresent(UserItemData.self, forKey: .userData)
        childCount = try c.decodeIfPresent(Int.self, forKey: .childCount)
        recursiveItemCount = try c.decodeIfPresent(Int.self, forKey: .recursiveItemCount)
        seriesId = try c.decodeIfPresent(String.self, forKey: .seriesId)
        seriesName = try c.decodeIfPresent(String.self, forKey: .seriesName)
        seasonId = try c.decodeIfPresent(String.self, forKey: .seasonId)
        parentIndexNumber = try c.decodeIfPresent(Int.self, forKey: .parentIndexNumber)
        indexNumber = try c.decodeIfPresent(Int.self, forKey: .indexNumber)
        indexNumberEnd = try c.decodeIfPresent(Int.self, forKey: .indexNumberEnd)
        imageTags = try c.decodeIfPresent([String: String].self, forKey: .imageTags) ?? [:]
        backdropImageTags = try c.decodeIfPresent([String].self, forKey: .backdropImageTags) ?? []
        seriesPrimaryImageTag = try c.decodeIfPresent(String.self, forKey: .seriesPrimaryImageTag)
        parentBackdropItemId = try c.decodeIfPresent(String.self, forKey: .parentBackdropItemId)
        parentBackdropImageTags = try c.decodeIfPresent([String].self, forKey: .parentBackdropImageTags) ?? []
        parentThumbItemId = try c.decodeIfPresent(String.self, forKey: .parentThumbItemId)
        parentThumbImageTag = try c.decodeIfPresent(String.self, forKey: .parentThumbImageTag)
        parentLogoItemId = try c.decodeIfPresent(String.self, forKey: .parentLogoItemId)
        parentLogoImageTag = try c.decodeIfPresent(String.self, forKey: .parentLogoImageTag)
        imageBlurHashes = try c.decodeIfPresent([String: [String: String]].self, forKey: .imageBlurHashes) ?? [:]
        mediaSources = try c.decodeIfPresent([MediaSourceInfo].self, forKey: .mediaSources) ?? []
    }
}

struct MediaSourceInfo: Decodable, Sendable {
    var id: String
    var name: String?
    var container: String?
    var size: Int?
    var bitrate: Int?
    var runTimeTicks: Int?
    var mediaStreams: [MediaStream]
    var supportsDirectPlay: Bool
    var supportsDirectStream: Bool
    var supportsTranscoding: Bool
    var transcodingUrl: String?
    var transcodeReasons: [String]

    enum CodingKeys: String, CodingKey {
        case id = "Id", name = "Name", container = "Container", size = "Size", bitrate = "Bitrate"
        case runTimeTicks = "RunTimeTicks", mediaStreams = "MediaStreams", supportsDirectPlay = "SupportsDirectPlay"
        case supportsDirectStream = "SupportsDirectStream", supportsTranscoding = "SupportsTranscoding"
        case transcodingUrl = "TranscodingUrl", transcodeReasons = "TranscodeReasons"
    }

    init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        name = try c.decodeIfPresent(String.self, forKey: .name)
        container = try c.decodeIfPresent(String.self, forKey: .container)
        size = try c.decodeIfPresent(Int.self, forKey: .size)
        bitrate = try c.decodeIfPresent(Int.self, forKey: .bitrate)
        runTimeTicks = try c.decodeIfPresent(Int.self, forKey: .runTimeTicks)
        mediaStreams = try c.decodeIfPresent([MediaStream].self, forKey: .mediaStreams) ?? []
        supportsDirectPlay = try c.decodeIfPresent(Bool.self, forKey: .supportsDirectPlay) ?? false
        supportsDirectStream = try c.decodeIfPresent(Bool.self, forKey: .supportsDirectStream) ?? false
        supportsTranscoding = try c.decodeIfPresent(Bool.self, forKey: .supportsTranscoding) ?? false
        transcodingUrl = try c.decodeIfPresent(String.self, forKey: .transcodingUrl)
        transcodeReasons = try c.decodeIfPresent([String].self, forKey: .transcodeReasons) ?? []
    }
}

struct MediaStream: Decodable, Sendable {
    var index: Int
    var type: String
    var codec: String?
    var profile: String?
    var level: Double?
    var language: String?
    var title: String?
    var displayTitle: String?
    var width: Int?
    var height: Int?
    var bitDepth: Int?
    var bitRate: Int?
    var realFrameRate: Double?
    var averageFrameRate: Double?
    var channels: Int?
    var channelLayout: String?
    var sampleRate: Int?
    var isDefault: Bool
    var isForced: Bool
    var isHearingImpaired: Bool
    var isExternal: Bool
    var isInterlaced: Bool
    var videoRangeType: String?
    var dvProfile: Int?
    var dvBlSignalCompatibilityId: Int?
    var elPresentFlag: Int?
    var deliveryUrl: String?

    enum CodingKeys: String, CodingKey {
        case index = "Index", type = "Type", codec = "Codec", profile = "Profile", level = "Level", language = "Language"
        case title = "Title", displayTitle = "DisplayTitle", width = "Width", height = "Height", bitDepth = "BitDepth"
        case bitRate = "BitRate", realFrameRate = "RealFrameRate", averageFrameRate = "AverageFrameRate"
        case channels = "Channels", channelLayout = "ChannelLayout", sampleRate = "SampleRate", isDefault = "IsDefault"
        case isForced = "IsForced", isHearingImpaired = "IsHearingImpaired", isExternal = "IsExternal"
        case isInterlaced = "IsInterlaced", videoRangeType = "VideoRangeType", dvProfile = "DvProfile"
        case dvBlSignalCompatibilityId = "DvBlSignalCompatibilityId", elPresentFlag = "ElPresentFlag", deliveryUrl = "DeliveryUrl"
    }

    init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        index = try c.decode(Int.self, forKey: .index)
        type = try c.decode(String.self, forKey: .type)
        codec = try c.decodeIfPresent(String.self, forKey: .codec)
        profile = try c.decodeIfPresent(String.self, forKey: .profile)
        level = try c.decodeIfPresent(Double.self, forKey: .level)
        language = try c.decodeIfPresent(String.self, forKey: .language)
        title = try c.decodeIfPresent(String.self, forKey: .title)
        displayTitle = try c.decodeIfPresent(String.self, forKey: .displayTitle)
        width = try c.decodeIfPresent(Int.self, forKey: .width)
        height = try c.decodeIfPresent(Int.self, forKey: .height)
        bitDepth = try c.decodeIfPresent(Int.self, forKey: .bitDepth)
        bitRate = try c.decodeIfPresent(Int.self, forKey: .bitRate)
        realFrameRate = try c.decodeIfPresent(Double.self, forKey: .realFrameRate)
        averageFrameRate = try c.decodeIfPresent(Double.self, forKey: .averageFrameRate)
        channels = try c.decodeIfPresent(Int.self, forKey: .channels)
        channelLayout = try c.decodeIfPresent(String.self, forKey: .channelLayout)
        sampleRate = try c.decodeIfPresent(Int.self, forKey: .sampleRate)
        isDefault = try c.decodeIfPresent(Bool.self, forKey: .isDefault) ?? false
        isForced = try c.decodeIfPresent(Bool.self, forKey: .isForced) ?? false
        isHearingImpaired = try c.decodeIfPresent(Bool.self, forKey: .isHearingImpaired) ?? false
        isExternal = try c.decodeIfPresent(Bool.self, forKey: .isExternal) ?? false
        isInterlaced = try c.decodeIfPresent(Bool.self, forKey: .isInterlaced) ?? false
        videoRangeType = try c.decodeIfPresent(String.self, forKey: .videoRangeType)
        dvProfile = try c.decodeIfPresent(Int.self, forKey: .dvProfile)
        dvBlSignalCompatibilityId = try c.decodeIfPresent(Int.self, forKey: .dvBlSignalCompatibilityId)
        elPresentFlag = try c.decodeIfPresent(Int.self, forKey: .elPresentFlag)
        deliveryUrl = try c.decodeIfPresent(String.self, forKey: .deliveryUrl)
    }
}

struct MediaSegmentDto: Decodable, Sendable {
    var type: String
    var startTicks: Int
    var endTicks: Int

    enum CodingKeys: String, CodingKey { case type = "Type", startTicks = "StartTicks", endTicks = "EndTicks" }
}

/// `POST Items/{id}/PlaybackInfo` body. Optional fields are sent as `null`, like the desktop.
struct PlaybackInfoRequest: Encodable, Sendable {
    var userId: String
    var maxStreamingBitrate: Int?
    var startTimeTicks: Int?
    var audioStreamIndex: Int?
    var subtitleStreamIndex: Int?
    var mediaSourceId: String?
    var deviceProfile: JSONValue
    var enableDirectPlay = true
    var enableDirectStream = true
    var enableTranscoding = true
    var allowVideoStreamCopy = true
    var allowAudioStreamCopy = true
    var autoOpenLiveStream = true

    enum CodingKeys: String, CodingKey {
        case userId = "UserId", maxStreamingBitrate = "MaxStreamingBitrate", startTimeTicks = "StartTimeTicks"
        case audioStreamIndex = "AudioStreamIndex", subtitleStreamIndex = "SubtitleStreamIndex", mediaSourceId = "MediaSourceId"
        case deviceProfile = "DeviceProfile", enableDirectPlay = "EnableDirectPlay", enableDirectStream = "EnableDirectStream"
        case enableTranscoding = "EnableTranscoding", allowVideoStreamCopy = "AllowVideoStreamCopy"
        case allowAudioStreamCopy = "AllowAudioStreamCopy", autoOpenLiveStream = "AutoOpenLiveStream"
    }

    func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(userId, forKey: .userId)
        try c.encode(maxStreamingBitrate, forKey: .maxStreamingBitrate)
        try c.encode(startTimeTicks, forKey: .startTimeTicks)
        try c.encode(audioStreamIndex, forKey: .audioStreamIndex)
        try c.encode(subtitleStreamIndex, forKey: .subtitleStreamIndex)
        try c.encode(mediaSourceId, forKey: .mediaSourceId)
        try c.encode(deviceProfile, forKey: .deviceProfile)
        try c.encode(enableDirectPlay, forKey: .enableDirectPlay)
        try c.encode(enableDirectStream, forKey: .enableDirectStream)
        try c.encode(enableTranscoding, forKey: .enableTranscoding)
        try c.encode(allowVideoStreamCopy, forKey: .allowVideoStreamCopy)
        try c.encode(allowAudioStreamCopy, forKey: .allowAudioStreamCopy)
        try c.encode(autoOpenLiveStream, forKey: .autoOpenLiveStream)
    }
}

struct PlaybackInfoResponse: Decodable, Sendable {
    var mediaSources: [MediaSourceInfo]
    var playSessionId: String?
    var errorCode: String?

    enum CodingKeys: String, CodingKey { case mediaSources = "MediaSources", playSessionId = "PlaySessionId", errorCode = "ErrorCode" }

    init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        mediaSources = try c.decodeIfPresent([MediaSourceInfo].self, forKey: .mediaSources) ?? []
        playSessionId = try c.decodeIfPresent(String.self, forKey: .playSessionId)
        errorCode = try c.decodeIfPresent(String.self, forKey: .errorCode)
    }
}

/// Body of `Sessions/Playing`, `…/Progress` and `…/Stopped`.
struct PlaybackProgressInfo: Encodable, Sendable {
    var itemId: String
    var mediaSourceId: String
    var playSessionId: String?
    var positionTicks: Int
    var isPaused: Bool
    var isMuted: Bool
    var volumeLevel: Int
    var playMethod: String
    var audioStreamIndex: Int?
    var subtitleStreamIndex: Int
    var canSeek = true
    var eventName: String?

    enum CodingKeys: String, CodingKey {
        case itemId = "ItemId", mediaSourceId = "MediaSourceId", playSessionId = "PlaySessionId", positionTicks = "PositionTicks"
        case isPaused = "IsPaused", isMuted = "IsMuted", volumeLevel = "VolumeLevel", playMethod = "PlayMethod"
        case audioStreamIndex = "AudioStreamIndex", subtitleStreamIndex = "SubtitleStreamIndex", canSeek = "CanSeek", eventName = "EventName"
    }

    func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(itemId, forKey: .itemId)
        try c.encode(mediaSourceId, forKey: .mediaSourceId)
        try c.encode(playSessionId, forKey: .playSessionId)
        try c.encode(positionTicks, forKey: .positionTicks)
        try c.encode(isPaused, forKey: .isPaused)
        try c.encode(isMuted, forKey: .isMuted)
        try c.encode(volumeLevel, forKey: .volumeLevel)
        try c.encode(playMethod, forKey: .playMethod)
        try c.encode(audioStreamIndex, forKey: .audioStreamIndex)
        try c.encode(subtitleStreamIndex, forKey: .subtitleStreamIndex)
        try c.encode(canSeek, forKey: .canSeek)
        try c.encode(eventName, forKey: .eventName)
    }
}

/// A Quick Connect attempt: show `code` to the person, then poll with `secret`.
public struct QuickConnectResult: Decodable, Sendable {
    public var secret: String
    public var code: String
    public var authenticated: Bool

    enum CodingKeys: String, CodingKey { case secret = "Secret", code = "Code", authenticated = "Authenticated" }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        secret = try c.decode(String.self, forKey: .secret)
        code = try c.decode(String.self, forKey: .code)
        authenticated = try c.decodeIfPresent(Bool.self, forKey: .authenticated) ?? false
    }
}
