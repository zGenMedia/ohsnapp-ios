import Foundation

/// A text column that may be missing or null in a reply: decoded as "" instead of failing the whole row.
@propertyWrapper
struct Txt: Decodable, Hashable {
    var wrappedValue: String
    init(wrappedValue: String = "") { self.wrappedValue = wrappedValue }
    init(from decoder: Decoder) throws { wrappedValue = (try? decoder.singleValueContainer().decode(String.self)) ?? "" }
}
extension KeyedDecodingContainer {
    func decode(_ type: Txt.Type, forKey key: Key) throws -> Txt { (try? decodeIfPresent(Txt.self, forKey: key)) ?? Txt() }
}

// Rows from the database. Names are the database's column names in camelCase (snake_case is converted
// when decoding). Almost everything is optional so a missing column never stops the app.

/// My own row in public.profiles (only I can read all of it).
struct MyProfile: Decodable, Equatable {
    @Txt var id: String = ""
    @Txt var displayName: String = ""
    var birthdate: String?
    var gender: String?
    var showMe: [String]?
    var community: String?
    var selfDescribed: String?
    var lookingFor: [String]?
    var intent: String?
    var ageMin: Int?
    var ageMax: Int?
    var city: String?
    var country: String?
    var province: String?
    var bio: String?
    var promptQ: String?
    var promptA: String?
    var photos: [String]?
    var consentSensitiveAt: String?
    var newsOptInAt: String?
    var locationOn: Bool?
    var lat: Double?
    var lng: Double?
    var locationSource: String?
    var maxKm: Int?
    var showDistance: Bool?
    var isPrivate: Bool?
    var hideActive: Bool?
    var browsePrivate: Bool?
    var isAdmin: Bool?
    /// Demo login (separate demo world; the server shows it demo profiles even in founding-member mode).
    var isDemo: Bool?
    var verifiedAt: String?
    var photoNotice: String?
    var listeningText: String?
    var listeningUrl: String?
    var occupation: String?
    var education: String?
    var heightCm: Int?
    var languages: [String]?
    var interests: [String]?
    var hasKids: String?
    var wantsKids: String?
    var drinking: String?
    var smoking: String?
    var heardFrom: String?
    var travelCity: String?
    var travelUntil: String?
    // v35: profile code (= invite code), region, ethnicity, stats switch
    var inviteCode: String?
    var region: String?
    var ethnicity: [String]?
    var showStats: Bool?
    /// My wishlist link (only my matches can see it; v37).
    var wishlistUrl: String?
    /// v44: up to 3 first-date ideas.
    var dateIdeas: [String]?
    // v36: photo + name on my invite link preview. nil = default: on, but off in Quebec and for private profiles.
    var shareFace: Bool?

    var pics: [String] { (photos ?? []).filter { !$0.hasPrefix("data:") } }
    var looking: [String] { lookingFor ?? [] }
    var shows: [String] { showMe ?? [] }
    var minAge: Int { ageMin ?? 21 }
    var maxAge: Int { ageMax ?? 45 }
    var demo: Bool { isDemo ?? false }
    var admin: Bool { isAdmin ?? false }
    var priv: Bool { isPrivate ?? false }
    var locOn: Bool { locationOn ?? false }
    var homeCountry: String { (country?.isEmpty == false ? country : nil) ?? "Canada" }
}

/// What other members may see about someone (public_profile() in the database).
struct PublicProfile: Decodable, Identifiable, Hashable {
    @Txt var id: String = ""
    @Txt var displayName: String = ""
    var age: Int?
    var gender: String?
    var community: String?
    var selfDescribed: String?
    var intent: String?
    var city: String?
    var country: String?
    var province: String?
    var bio: String?
    var promptQ: String?
    var promptA: String?
    var photos: [String]?
    var verified: Bool?
    /// Admin-only demo profile (the website shows a "Demo" tag).
    var demo: Bool?
    var occupation: String?
    var education: String?
    var heightCm: Int?
    var languages: [String]?
    var interests: [String]?
    var hasKids: String?
    var wantsKids: String?
    var drinking: String?
    var smoking: String?
    var distanceKm: Int?
    var listeningText: String?
    var listeningUrl: String?
    var travelCity: String?
    var travelUntil: String?
    var lastActive: String?
    /// My chemistry score with this person, 0..100, or nil until we have both taken the quiz.
    var chemistry: Int?
    /// Shown again in a "second look" (someone I passed on or saved) once I have seen everyone new.
    var secondLook: Bool?
    /// Only from who_viewed_me().
    var viewedAt: String?
    // Only from profile_view(): where I stand with this person.
    var matchId: String?
    var myChoice: String?
    var likesMe: Bool?
    /// Only from who_likes_me().
    var likedAt: String?
    /// A note sent with a request ("code" = they found me with my profile code).
    var note: String?
    var via: String?
    // v35: region, ethnicity, notes and stats
    var region: String?
    var ethnicity: [String]?
    var theirNote: String?
    var myNote: String?
    var stats: ProfileStats?
    /// v44: up to 3 first-date ideas.
    var dateIdeas: [String]?

    var pics: [String] { (photos ?? []).filter { !$0.hasPrefix("data:") } }
    var isVerified: Bool { verified ?? false }
    var isDemo: Bool { demo ?? false }
    var nameAge: String { displayName + (age.map { ", \($0)" } ?? "") }
}

struct MatchRow: Decodable, Hashable {
    var matchId: String
    var createdAt: String
    var other: PublicProfile
    var lastBody: String?
    var lastAt: String?
    var lastSender: String?
    /// I turned chat off with this person (v37).
    var chatOff: Bool?
    /// Messages from them I have not read yet (v37).
    var unread: Int?
}

struct SwipeRow: Decodable, Hashable { var kind: String; var at: String; var other: PublicProfile }

struct Message: Decodable, Identifiable, Hashable {
    var id: Int64 = 0
    @Txt var matchId: String = ""
    @Txt var sender: String = ""
    @Txt var body: String = ""
    @Txt var createdAt: String = ""
    /// Set when this message is a view-once photo or video.
    var snapId: Int64?
    /// Set when this message is a gift (v37).
    var giftId: Int64?
    /// The message this one answers (v37).
    var replyTo: Int64?
}

/// Chat rules from chat_rules(): how many days messages stay (0 = kept), video limits.
struct ChatRules: Decodable, Hashable { var keepDays: Int = 30; var videoSeconds: Int = 30; var videoMb: Int = 30 }
/// For the Matches tab badge (unread_chats()).
struct UnreadCount: Decodable, Hashable { var chats: Int = 0; var messages: Int = 0 }
/// What open_snap2 gives back.
struct SnapOpen2: Decodable { var path: String; var kind: String? }

/// Likes my profile received and profiles I passed on (profile_stats()).
struct ProfileStats: Decodable, Hashable { var likes: Int = 0; var passes: Int = 0; var shown: Bool? }
/// One face on the sign-in wall (intro_wall()).
struct WallFace: Decodable, Hashable, Identifiable { var id: String; var displayName: String; var photo: String? }
/// Where a view-once photo stands.
struct SnapState: Decodable, Hashable { var id: Int64; var sender: String?; var openedAt: String?; var deletedAt: String?; var kind: String? }

struct FeedAuthor: Decodable, Hashable {
    var id: String?
    var displayName: String?
    var community: String?
    var photo: String?
}

struct FeedPost: Decodable, Identifiable, Hashable {
    var id: Int64
    var body: String
    var createdAt: String
    var author: FeedAuthor
    var mine: Bool?
}

struct ConsentRow: Decodable, Hashable { var purpose: String; var granted: Bool; var at: String }

struct PrivacyRequest: Decodable, Hashable { var kind: String; var status: String?; var createdAt: String?; var response: String? }

struct SiteStatus: Decodable { var prelaunch: Bool? ; var goal: Int?; var members: Int?; var demoOpen: Bool? }

/// Today's likes (like_status() in the database). The admin sets the number on the website; 0 = no limit.
struct LikeStatus: Decodable {
    var limit: Int?
    var used: Int?
    var left: Int?
    var unlimited: Bool?
    var resetsAt: String?
    var isUnlimited: Bool { unlimited ?? true }
}

struct CountryStatus: Decodable { var open: Bool?; var members: Int?; var goal: Int? }

struct CircleFace: Decodable, Hashable { var id: String?; var displayName: String?; var photo: String?; var vip: Bool? }

struct InviteCircle: Decodable {
    var code: String?
    var vip: Bool?
    var vipCode: String?
    var vipCap: Int?
    var vipLeft: Int?
    var invitedBy: CircleFace?
    var fromTeam: Bool?
    var invited: [CircleFace]?
}

struct MeetupHost: Decodable, Hashable { var id: String?; var displayName: String?; var community: String?; var photo: String?; var demo: Bool? }

/// One row from meetups_near().
struct Meetup: Decodable, Identifiable, Hashable {
    var id: Int64
    var title: String?
    var details: String?
    var place: String?
    var city: String?
    var startsAt: String?
    var mine: Bool?
    var km: Int?
    var going: Int?
    var iGo: Bool?
    var host: MeetupHost?
}

extension PublicProfile {
    /// A small profile made from a name and photo (Lounge authors, meet-up hosts); the full one loads when opened.
    static func stub(id: String?, name: String?, community: String?, photo: String?, demo: Bool? = nil) -> PublicProfile {
        var p = PublicProfile()
        p.id = id ?? ""; p.displayName = name ?? ""; p.community = community; p.photos = photo.map { [$0] }; p.demo = demo
        return p
    }
}
