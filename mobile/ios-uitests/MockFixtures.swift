import Foundation

enum MockFixtures {
    static let defaultLocale: [String: Any] = [
        "id": 1,
        "name": "baltimore-maryland-united_states",
        "city": "Baltimore",
        "region_name": "Maryland",
        "region_code": "MD",
        "country": "US",
        "time_zone": "America/New_York",
        "icon_url": NSNull(),
        "current_session_start_date": "2025-01-01",
        "generic_portal_urls": [String](),
    ]

    static func currentUser(themeMode: String = "auto") -> [String: Any] {
        return [
            "id": 1,
            "full_name": "Jane Doe",
            "email": "jane@example.com",
            "phone": "+14105550199",
            "invite_url": "https://app.sway.vote/invite/abc",
            "is_email_verified": true,
            "is_registration_complete": true,
            "registration_status": "completed",
            "is_registered_to_vote": true,
            "sms_notifications_enabled": false,
            "theme_mode": themeMode,
            "is_sway_admin": false,
            "address": [
                "street": "100 Holliday St",
                "street2": NSNull(),
                "city": "Baltimore",
                "region_code": "MD",
                "postal_code": "21202",
                "country": "US",
            ],
        ]
    }

    static let district1: [String: Any] = [
        "name": "District 1",
        "number": 1,
        "region_code": "MD",
    ]

    static let legislator10Summary: [String: Any] = [
        "id": 10,
        "full_name": "Jane Smith",
        "first_name": "Jane",
        "last_name": "Smith",
        "title": "Councilmember",
        "party": "D",
        "photo_url": NSNull(),
        "email": "jane.smith@baltimorecity.gov",
        "phone": "410-555-0100",
        "twitter": "janesmith",
        "link": "https://baltimore.legistar.com/People.aspx",
        "active": true,
        "term_start_year": 2024,
        "term_end_year": 2028,
        "district": district1,
        "user_legislator_score": [
            "count_agreed": 4,
            "count_disagreed": 1,
            "count_no_legislator_vote": 0,
            "count_legislator_abstained": 0,
            "legislator_district_score": [
                "comparison_suppressed": false,
                "agreed_percent": 75,
                "disagreed_percent": 25,
                "no_legislator_vote_percent": 0,
                "legislator_abstained_percent": 0,
                "voter_agreement_percent": 75,
            ],
            "legislator_locale_score": [
                "comparison_suppressed": false,
                "agreed_percent": 70,
                "disagreed_percent": 30,
                "no_legislator_vote_percent": 0,
                "legislator_abstained_percent": 0,
                "voter_agreement_percent": 70,
            ],
        ],
        "lifetime_score": [
            "count_agreed": 4,
            "count_disagreed": 1,
            "count_no_legislator_vote": 0,
            "count_legislator_abstained": 0,
            "legislator_district_score": [
                "comparison_suppressed": false,
                "agreed_percent": 75,
                "disagreed_percent": 25,
                "no_legislator_vote_percent": 0,
                "legislator_abstained_percent": 0,
                "voter_agreement_percent": 75,
            ],
            "legislator_locale_score": [
                "comparison_suppressed": false,
                "agreed_percent": 70,
                "disagreed_percent": 30,
                "no_legislator_vote_percent": 0,
                "legislator_abstained_percent": 0,
                "voter_agreement_percent": 70,
            ],
        ],
    ]

    static func bill42(userVote: [String: Any]? = nil, includeDetailArrays: Bool = false) -> [String: Any] {
        var bill: [String: Any] = [
            "id": 42,
            "external_id": "CB-25-0001",
            "title": "Affordable Housing Preservation Act\n\nAn ordinance establishing a Baltimore housing preservation fund.",
            "summary": "Creates a dedicated preservation fund for affordable rental housing across Baltimore neighborhoods.",
            "summary_ai_unreviewed": false,
            "link": "https://baltimore.legistar.com/Legislation.aspx",
            "chamber": "Council",
            "category": "housing",
            "categories": ["housing"],
            "status": "passed",
            "active": true,
            "legislator_id": 10,
            "sway_locale_id": 1,
            "scheduled_release_date_utc": "2026-01-01",
            "vote_date_time_utc": NSNull(),
            "introduced_date_time_utc": "2025-12-01T00:00:00Z",
            "house_vote_date_time_utc": NSNull(),
            "senate_vote_date_time_utc": NSNull(),
            "user_vote": userVote ?? NSNull(),
            "bill_score": [
                "id": 5,
                "bill_id": 42,
                "for_percent": 65,
                "against_percent": 35,
                "comparison_suppressed": false,
            ],
        ]
        if includeDetailArrays {
            bill["related_articles"] = [[String: Any]]()
            bill["news_testimonies"] = [[String: Any]]()
        }
        return bill
    }

    static func bill43(userVote: [String: Any]? = nil, includeDetailArrays: Bool = false) -> [String: Any] {
        var bill: [String: Any] = [
            "id": 43,
            "external_id": "CB-25-0002",
            "title": "Transit Corridor Signal Priority Act",
            "summary": "Prioritizes transit signal timing along major Baltimore bus corridors.",
            "summary_ai_unreviewed": false,
            "link": "https://baltimore.legistar.com/Legislation.aspx",
            "chamber": "Council",
            "category": "transit",
            "categories": ["transit"],
            "status": "committee",
            "active": true,
            "legislator_id": 10,
            "sway_locale_id": 1,
            "scheduled_release_date_utc": "2025-11-01",
            "vote_date_time_utc": NSNull(),
            "introduced_date_time_utc": "2025-10-15T00:00:00Z",
            "house_vote_date_time_utc": NSNull(),
            "senate_vote_date_time_utc": NSNull(),
            "user_vote": userVote ?? NSNull(),
            "bill_score": [
                "id": 6,
                "bill_id": 43,
                "for_percent": 72,
                "against_percent": 28,
                "comparison_suppressed": false,
            ],
        ]
        if includeDetailArrays {
            bill["related_articles"] = [[String: Any]]()
            bill["news_testimonies"] = [[String: Any]]()
        }
        return bill
    }

    static func bootstrapPayload(authenticated: Bool, themeMode: String, voteForBill42: [String: Any]?) -> [String: Any] {
        return [
            "current_user": authenticated ? currentUser(themeMode: themeMode) : NSNull(),
            "locale": defaultLocale,
            "sway_locale": defaultLocale,
            "sway_locales": [defaultLocale],
            "bill_of_the_month": bill42(userVote: authenticated ? voteForBill42 : nil),
            "feature_flags": [String: Any](),
            "unread_notification_count": 0,
            "min_supported_version": "1.0.0",
            "latest_version": "1.0.0",
        ]
    }

    static func feedPayload(voteForBill42: [String: Any]?) -> [String: Any] {
        let userSupport: Any = voteForBill42?["support"] ?? NSNull()
        return [
            "items": [
                [
                    "key": "botm-42",
                    "kind": "bill_of_the_month_released",
                    "occurred_at": "2026-01-15T12:00:00Z",
                    "sway_locale": [
                        "id": 1,
                        "name": "Baltimore",
                    ],
                    "bill": [
                        "id": 42,
                        "external_id": "CB-25-0001",
                        "title": "Affordable Housing Preservation Act",
                        "summary": "Creates a dedicated preservation fund.",
                        "summary_ai_unreviewed": false,
                        "view_count": 10,
                        "share_count": 2,
                    ],
                    "legislator": NSNull(),
                    "legislators": [[String: Any]](),
                    "organization": NSNull(),
                    "user_support": userSupport,
                    "legislator_support": NSNull(),
                    "agreement": NSNull(),
                ],
            ],
            "feed_cursor": NSNull(),
            "feed_search": NSNull(),
            "feed_match_count": 1,
        ]
    }

    static func billDetailPayload(billId: Int, userVote: [String: Any]?) -> [String: Any] {
        let billDict = billId == 43
            ? bill43(userVote: userVote, includeDetailArrays: true)
            : bill42(userVote: userVote, includeDetailArrays: true)

        let orgPositions: [[String: Any]] = billId == 42
            ? [
                [
                    "id": 3,
                    "bill_id": 42,
                    "support": "FOR",
                    "summary": "Strong support for neighborhood preservation.",
                    "summary_ai_unreviewed": false,
                    "source_kind": "organization",
                    "source_url": "https://example.org/pos",
                    "organization": [
                        "id": 7,
                        "name": "Baltimore Housing Coalition",
                        "icon_url": NSNull(),
                        "managed_on_sway": false,
                    ],
                ],
            ]
            : []

        return [
            "bill": billDict,
            "sponsor": legislator10Summary,
            "user_vote": userVote ?? NSNull(),
            "bill_score": [
                "id": billId == 43 ? 6 : 5,
                "bill_id": billId,
                "for_percent": billId == 43 ? 72 : 65,
                "against_percent": billId == 43 ? 28 : 35,
                "comparison_suppressed": false,
                "districts": [
                    [
                        "district": district1,
                        "comparison_suppressed": false,
                        "for_percent": 70,
                        "against_percent": 30,
                        "at_large": false,
                        "legislator_names": ["Jane Smith"],
                    ],
                ],
            ],
            "districts": [district1],
            "organizations": orgPositions,
            "public_testimony_counts": [
                "total": 2,
                "support": 1,
                "oppose": 1,
                "neutral": 0,
            ],
        ]
    }

    static let publicTestimonyLettersPayload: [[String: Any]] = [
        [
            "position": 1,
            "label": "Resident Letter #1",
            "stance": "support",
            "body_text": "Strong support for preserving affordable rental housing in Baltimore.",
        ],
        [
            "position": 2,
            "label": "Resident Letter #2",
            "stance": "oppose",
            "body_text": "Requesting clearer oversight rules before allocating fund disbursements.",
        ],
    ]

    static func billsListPayload(listMode: String, votesByBillId: [Int: [String: Any]]) -> [String: Any] {
        return [
            "bills": [
                bill42(userVote: votesByBillId[42]),
                bill43(userVote: votesByBillId[43]),
            ],
            "bills_total": 2,
            "all_categories": ["housing", "transit"],
            "list_mode": listMode,
            "legislative_sessions": [
                [
                    "id": 1,
                    "name": "2025-2026",
                    "active": true,
                ],
            ],
            "selected_legislative_session_id": 1,
        ]
    }

    static let legislatorsListPayload: [String: Any] = [
        "legislators": [legislator10Summary],
        "waiting_for_new_term": false,
        "history": [
            "sessions": [
                [
                    "session_label": "2020-2024",
                    "entries": [
                        [
                            "legislator": [
                                "id": 11,
                                "full_name": "Marcus Brooks",
                                "title": "Councilmember",
                                "photo_url": NSNull(),
                            ],
                            "term": [
                                "term_start_year": 2020,
                                "term_end_year": 2024,
                                "title": "Councilmember",
                                "district": [
                                    "name": "District 1",
                                    "number": 1,
                                ],
                            ],
                            "score": [
                                "count_agreed": 3,
                                "count_disagreed": 1,
                                "count_no_legislator_vote": 0,
                                "count_legislator_abstained": 0,
                            ],
                            "ended_reason": "term_ended",
                        ],
                    ],
                ],
            ],
        ],
    ]

    static func legislatorDetailPayload(id: Int, voteForBill42: [String: Any]?) -> [String: Any] {
        var leg = legislator10Summary
        leg["id"] = id
        leg["terms"] = [
            [
                "id": 100,
                "session_label": "2024-2028",
                "term_start_year": 2024,
                "term_end_year": 2028,
                "began_on": "2024-12-01",
                "ended_on": NSNull(),
                "district_name": "District 1",
                "is_executive": false,
                "active": true,
                "district_score": [
                    "comparison_suppressed": false,
                    "agreed_percent": 75,
                    "disagreed_percent": 25,
                    "no_legislator_vote_percent": 0,
                    "legislator_abstained_percent": 0,
                    "voter_agreement_percent": 75,
                ],
                "locale_score": [
                    "comparison_suppressed": false,
                    "agreed_percent": 70,
                    "disagreed_percent": 30,
                    "no_legislator_vote_percent": 0,
                    "legislator_abstained_percent": 0,
                    "voter_agreement_percent": 70,
                ],
                "user_score": [
                    "count_agreed": 4,
                    "count_disagreed": 1,
                    "count_no_legislator_vote": 0,
                    "count_legislator_abstained": 0,
                ],
                "correction_explanation": NSNull(),
            ],
        ]
        let userVoteSupport: Any = voteForBill42?["support"] ?? "FOR"
        leg["bill_of_the_month_votes"] = [
            [
                "bill_id": 42,
                "external_id": "CB-25-0001",
                "title": "Affordable Housing Preservation Act",
                "scheduled_release_date_utc": "2026-01-01",
                "status": "passed",
                "legislator_vote": "FOR",
                "user_vote": userVoteSupport,
                "alignment": (userVoteSupport as? String) == "AGAINST" ? "disagreed" : "agreed",
            ],
        ]
        return ["legislator": leg]
    }

    static let organization7: [String: Any] = [
        "id": 7,
        "name": "Baltimore Housing Coalition",
        "icon_url": NSNull(),
        "sway_locale_id": 1,
        "sway_locale_slug": "Baltimore",
        "created_at": "2025-01-01T00:00:00Z",
        "managed_on_sway": false,
    ]

    static let defaultFollowPrefs: [String: Any] = [
        "notify_on_new_position": true,
        "notify_on_support_change": true,
        "notify_on_summary_change": true,
        "notification_cadence": "every_change",
    ]

    static func orgsListPayload(
        followsByOrgId: [Int: Int],
        followPrefsByOrgId: [Int: [String: Any]]
    ) -> [String: Any] {
        var userFollows: [String: Int] = [:]
        for (orgId, followId) in followsByOrgId {
            userFollows[String(orgId)] = followId
        }
        var prefsMap: [String: Any] = [:]
        for (orgId, prefs) in followPrefsByOrgId {
            prefsMap[String(orgId)] = prefs
        }
        return [
            "organizations": [organization7],
            "applied_filters": ["locale_id": "1"],
            "user_follows": userFollows,
            "is_member_of_org_ids": [Int](),
            "user_follow_prefs": prefsMap,
            "current_user_org_defaults": defaultFollowPrefs,
        ]
    }

    static func orgDetailPayload(
        orgId: Int,
        followId: Int?,
        followPrefs: [String: Any]?
    ) -> [String: Any] {
        var org = organization7
        org["id"] = orgId
        var prefsMap: [String: Any] = [:]
        if let followPrefs = followPrefs {
            prefsMap[String(orgId)] = followPrefs
        }
        return [
            "organization": org,
            "organization_bill_positions": [
                [
                    "id": 3,
                    "bill_id": 42,
                    "support": "FOR",
                    "summary": "Strong support for neighborhood preservation.",
                    "summary_ai_unreviewed": false,
                    "source_kind": "organization",
                    "source_url": "https://example.org/pos",
                    "bill": [
                        "id": 42,
                        "external_id": "CB-25-0001",
                        "title": "Affordable Housing Preservation Act",
                    ],
                ],
            ],
            "current_user_follow_id": followId ?? NSNull(),
            "is_member_of_org_ids": [Int](),
            "user_follow_prefs": prefsMap,
            "current_user_org_defaults": defaultFollowPrefs,
        ]
    }
}

final class MockSwayRouter {
    private let lock = NSLock()
    private var signedOut = false
    private var themeMode = "auto"
    private var votesByBillId: [Int: [String: Any]] = [:]
    private var followsByOrgId: [Int: Int] = [:]
    private var followPrefsByOrgId: [Int: [String: Any]] = [:]
    private var notificationPrefs: [String: Bool] = [
        "botm_announcement": true,
        "legislator_voted": false,
        "vote_window_closing": false,
        "org_position_taken": false,
    ]
    private var orgDefaults: [String: Any] = [
        "org_position_taken": false,
        "org_position_cadence_default": "every_change",
        "notify_on_new_position_default": true,
        "notify_on_support_change_default": true,
        "notify_on_summary_change_default": true,
    ]

    func reset() {
        lock.lock()
        defer { lock.unlock() }
        signedOut = false
        themeMode = "auto"
        votesByBillId = [:]
        followsByOrgId = [:]
        followPrefsByOrgId = [:]
        notificationPrefs = [
            "botm_announcement": true,
            "legislator_voted": false,
            "vote_window_closing": false,
            "org_position_taken": false,
        ]
        orgDefaults = [
            "org_position_taken": false,
            "org_position_cadence_default": "every_change",
            "notify_on_new_position_default": true,
            "notify_on_support_change_default": true,
            "notify_on_summary_change_default": true,
        ]
    }

    func route(_ request: RecordedRequest) -> MockResponse {
        lock.lock()
        defer { lock.unlock() }

        let method = request.method
        let path = request.path

        if path == "/up" {
            return method == "HEAD" ? .empty(statusCode: 200) : .text("ok", statusCode: 200)
        }
        if path == "/cable" {
            return .empty(statusCode: 404)
        }
        if method == "PATCH" && path == "/api/v1/devices/push_token" {
            return .json([String: Any]())
        }
        if method == "DELETE" && path.hasPrefix("/api/v1/devices/") {
            signedOut = true
            return .empty(statusCode: 204)
        }
        if method == "POST" && path == "/api/v1/sessions/revoke_all" {
            signedOut = true
            return .empty(statusCode: 204)
        }
        if method == "GET" && path == "/api/v1/bootstrap" {
            let hasBearer = request.headers["authorization"]?.hasPrefix("Bearer ") ?? false
            let authenticated = hasBearer && !signedOut
            return .json(MockFixtures.bootstrapPayload(authenticated: authenticated, themeMode: themeMode, voteForBill42: votesByBillId[42]))
        }
        if method == "GET" && path == "/feed" {
            return .json(MockFixtures.feedPayload(voteForBill42: votesByBillId[42]))
        }
        if method == "POST" && path == "/user_votes" {
            let body = request.jsonDictionary ?? [:]
            let billId = (body["bill_id"] as? Int) ?? 42
            let support = (body["support"] as? String) ?? "FOR"
            votesByBillId[billId] = ["id": 99, "bill_id": billId, "support": support]
            return .json(["redirect": "/bills/\(billId)", "flash": "Vote saved!"])
        }
        if path.hasPrefix("/bills/") {
            return routeBillsSubpath(method: method, path: path, request: request)
        }
        if method == "GET" && (path == "/past_bills_of_the_month" || path == "/bills") {
            let mode = path == "/past_bills_of_the_month" ? "past_bills_of_the_month" : "all_bills"
            return .json(MockFixtures.billsListPayload(listMode: mode, votesByBillId: votesByBillId))
        }
        if method == "GET" && path == "/legislators" {
            return .json(MockFixtures.legislatorsListPayload)
        }
        if method == "GET" && path.hasPrefix("/legislators/"),
           let legId = Int(String(path.dropFirst("/legislators/".count))) {
            return .json(MockFixtures.legislatorDetailPayload(id: legId, voteForBill42: votesByBillId[42]))
        }
        if method == "GET" && path == "/public/organizations" {
            return .json(MockFixtures.orgsListPayload(followsByOrgId: followsByOrgId, followPrefsByOrgId: followPrefsByOrgId))
        }
        if method == "GET" && path.hasPrefix("/public/organizations/"),
           let orgId = Int(String(path.dropFirst("/public/organizations/".count))) {
            return .json(MockFixtures.orgDetailPayload(orgId: orgId, followId: followsByOrgId[orgId], followPrefs: followPrefsByOrgId[orgId]))
        }
        if method == "POST" && path == "/organization_follows" {
            let body = request.jsonDictionary ?? [:]
            let orgId = (body["organization_id"] as? Int) ?? 7
            let followId = 101
            followsByOrgId[orgId] = followId
            if let prefs = body["organization_follow"] as? [String: Any] {
                var merged = prefs
                merged["follow_id"] = followId
                merged["muted"] = false
                followPrefsByOrgId[orgId] = merged
            }
            return .json(["id": followId], statusCode: 201)
        }
        if method == "DELETE" && path.hasPrefix("/organization_follows/"),
           let followId = Int(String(path.dropFirst("/organization_follows/".count))) {
            for (orgId, existingId) in followsByOrgId where existingId == followId {
                followsByOrgId.removeValue(forKey: orgId)
                followPrefsByOrgId.removeValue(forKey: orgId)
            }
            return .empty(statusCode: 204)
        }
        if method == "PATCH" && path.hasPrefix("/organization_follows/") && path.hasSuffix("/preferences") {
            let trimmed = String(path.dropFirst("/organization_follows/".count).dropLast("/preferences".count))
            if let followId = Int(trimmed),
               let orgId = followsByOrgId.first(where: { $0.value == followId })?.key,
               let prefs = request.jsonDictionary?["organization_follow"] as? [String: Any] {
                var merged = prefs
                merged["follow_id"] = followId
                merged["muted"] = false
                followPrefsByOrgId[orgId] = merged
            }
            return .json([String: Any]())
        }
        if method == "PATCH" && path == "/users/preferences" {
            if let prefs = request.jsonDictionary?["preferences"] as? [String: Any],
               let nextTheme = prefs["theme_mode"] as? String {
                themeMode = nextTheme
            }
            return .json([String: Any]())
        }
        if path == "/api/v1/notification_preferences/org_defaults" {
            if method == "PATCH", let body = request.jsonDictionary {
                for key in [
                    "org_position_taken",
                    "org_position_cadence_default",
                    "notify_on_new_position_default",
                    "notify_on_support_change_default",
                    "notify_on_summary_change_default",
                ] {
                    if let val = body[key] {
                        orgDefaults[key] = val
                    }
                }
            }
            return .json(orgDefaults)
        }
        if method == "GET" && path == "/api/v1/notification_preferences" {
            let order = ["botm_announcement", "legislator_voted", "vote_window_closing", "org_position_taken"]
            let rows: [[String: Any]] = order.map { key in
                [
                    "key": key,
                    "enabled": notificationPrefs[key] ?? false,
                    "updated_at": "2026-01-01T00:00:00Z",
                ]
            }
            return .json(rows)
        }
        if method == "PATCH" && path.hasPrefix("/api/v1/notification_preferences/") {
            let key = String(path.dropFirst("/api/v1/notification_preferences/".count))
            let enabled = (request.jsonDictionary?["enabled"] as? Bool) ?? (notificationPrefs[key] ?? false)
            notificationPrefs[key] = enabled
            return .json([
                "key": key,
                "enabled": enabled,
                "updated_at": "2026-01-01T00:00:00Z",
            ])
        }

        return .notFound()
    }

    private func routeBillsSubpath(method: String, path: String, request: RecordedRequest) -> MockResponse {
        let components = path.split(separator: "/").map(String.init)
        guard components.count >= 2, components[0] == "bills", let billId = Int(components[1]) else {
            return .notFound()
        }
        if components.count == 2 && method == "GET" {
            return .json(MockFixtures.billDetailPayload(billId: billId, userVote: votesByBillId[billId]))
        }
        if components.count == 3 && components[2] == "summary_reports" && method == "POST" {
            return .json(["status": "ok"], statusCode: 201)
        }
        if components.count == 3 && components[2] == "public_testimony_letters" && method == "GET" {
            return .json(MockFixtures.publicTestimonyLettersPayload)
        }
        return .notFound()
    }
}
