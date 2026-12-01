//
//  LossyJSONDecodingTests.swift
//  StripePaymentSheetTests
//

import XCTest

@_spi(InternalOnlyAPI) import StripeCore
@testable import StripePaymentSheet

class LossyJSONDecodingTests: XCTestCase {

    private struct Item: Decodable, Equatable {
        let id: Int
    }

    private struct Root: Decodable, Equatable {
        let items: [Item]
        let name: String?
    }

    private struct Parent: Decodable, Equatable {
        let items: [Item]
    }

    private struct NestedRoot: Decodable, Equatable {
        let parent: Parent?
        let other: [Item]?
    }

    private struct DroppedEntrySummary: Equatable {
        let key: String
        let index: Int
    }

    private var droppedEntries: [LossyJSONDecoding.DroppedEntry] = []

    override func setUp() {
        super.setUp()
        droppedEntries = []
    }

    private func decode<T: Decodable>(_ type: T.Type, _ json: String, lossyArrays: [LossyJSONDecoding.LossyArray]) throws -> T {
        try LossyJSONDecoding.decode(
            type,
            from: Data(json.utf8),
            decoder: StripeJSONDecoder(),
            lossyArrays: lossyArrays,
            onDroppedEntry: { droppedEntries.append($0) }
        )
    }

    private var droppedEntrySummaries: [DroppedEntrySummary] {
        droppedEntries.map { DroppedEntrySummary(key: $0.key, index: $0.index) }
    }

    private static let rootItems = LossyJSONDecoding.LossyArray(keyPath: ["items"], elementType: Item.self)
    private static let nestedItems = LossyJSONDecoding.LossyArray(keyPath: ["parent", "items"], elementType: Item.self)

    func testDropsFailingEntriesAtRoot() throws {
        // Given an array whose second and fourth entries don't decode
        let json = #"{"items": [{"id": 1}, {"id": "two"}, {"id": 3}, "four", {"id": 5}], "name": "n"}"#

        // When it's decoded with the array marked lossy
        let root = try decode(Root.self, json, lossyArrays: [Self.rootItems])

        // Then the failing entries are dropped, and the rest are kept in order
        XCTAssertEqual(root, Root(items: [Item(id: 1), Item(id: 3), Item(id: 5)], name: "n"))
        // ...and each dropped entry is reported with the array's key and its index in the original array
        XCTAssertEqual(droppedEntrySummaries, [.init(key: "items", index: 1), .init(key: "items", index: 3)])
        // ...along with why it didn't decode
        XCTAssertTrue(droppedEntries.allSatisfy { $0.error is DecodingError })
    }

    func testDropsFailingEntriesAtNestedPath() throws {
        // Given a nested array whose first entry doesn't decode
        let json = #"{"parent": {"items": [{}, {"id": 2}]}}"#

        // When it's decoded with the nested array marked lossy
        let root = try decode(NestedRoot.self, json, lossyArrays: [Self.nestedItems])

        // Then the entry is dropped and reported with the joined key path
        XCTAssertEqual(root, NestedRoot(parent: Parent(items: [Item(id: 2)]), other: nil))
        XCTAssertEqual(droppedEntrySummaries, [.init(key: "parent.items", index: 0)])
    }

    func testDropsAllEntries() throws {
        // Given an array where no entry decodes
        let json = #"{"items": [null, {"id": "one"}]}"#

        // When it's decoded with the array marked lossy
        let root = try decode(Root.self, json, lossyArrays: [Self.rootItems])

        // Then the array decodes as empty, and both entries are reported
        XCTAssertEqual(root.items, [])
        XCTAssertEqual(droppedEntrySummaries, [.init(key: "items", index: 0), .init(key: "items", index: 1)])
    }

    func testPathsAreIndependent() throws {
        // Given two arrays with a failing entry each, only one of which is lossy
        let json = #"{"parent": {"items": [{"id": "x"}, {"id": 1}]}, "other": [{"id": 2}, {"id": "y"}]}"#

        // When it's decoded with only the nested array marked lossy
        // Then the other array's failing entry still fails the decode
        XCTAssertThrowsError(try decode(NestedRoot.self, json, lossyArrays: [Self.nestedItems]))

        // When both are marked lossy
        droppedEntries = []
        let otherItems = LossyJSONDecoding.LossyArray(keyPath: ["other"], elementType: Item.self)
        let root = try decode(NestedRoot.self, json, lossyArrays: [Self.nestedItems, otherItems])

        // Then each array drops its own failing entry
        XCTAssertEqual(root, NestedRoot(parent: Parent(items: [Item(id: 1)]), other: [Item(id: 2)]))
        XCTAssertEqual(droppedEntrySummaries, [.init(key: "parent.items", index: 0), .init(key: "other", index: 1)])
    }

    func testNullOptionalParentStaysNil() throws {
        // Given the lossy array's optional parent is null, or missing
        for json in [#"{"parent": null}"#, #"{}"#] {
            droppedEntries = []

            // When it's decoded
            let root = try decode(NestedRoot.self, json, lossyArrays: [Self.nestedItems])

            // Then the parent is nil, and nothing is reported
            XCTAssertNil(root.parent, json)
            XCTAssertTrue(droppedEntries.isEmpty, json)
        }
    }

    func testMissingNullOrMistypedArrayFallsThroughToNormalDecodeError() {
        // Given the lossy array is missing, null, not an array, or under a parent that isn't an object
        let cases: [(json: String, type: Decodable.Type, lossyArray: LossyJSONDecoding.LossyArray)] = [
            (#"{"name": "n"}"#, Root.self, Self.rootItems),
            (#"{"items": null}"#, Root.self, Self.rootItems),
            (#"{"items": {"id": 1}}"#, Root.self, Self.rootItems),
            (#"{"items": "x"}"#, Root.self, Self.rootItems),
            (#"{"parent": {}}"#, NestedRoot.self, Self.nestedItems),
            (#"{"parent": [{"items": []}]}"#, NestedRoot.self, Self.nestedItems),
            (#"{"parent": "x"}"#, NestedRoot.self, Self.nestedItems),
        ]
        for testCase in cases {
            droppedEntries = []

            // When it's decoded
            // Then it fails just like a plain decode
            XCTAssertThrowsError(try decodeExistential(testCase.type, testCase.json, lossyArray: testCase.lossyArray), testCase.json) { error in
                XCTAssertTrue(error is DecodingError, "\(testCase.json): \(error)")
                XCTAssertEqual(
                    String(describing: error),
                    String(describing: plainDecodeError(testCase.type, testCase.json)),
                    testCase.json
                )
            }
            // ...and nothing is reported as dropped
            XCTAssertTrue(droppedEntries.isEmpty, testCase.json)
        }
    }

    func testNonObjectRootFallsThroughToNormalDecodeError() {
        // Given JSON whose root isn't an object, or that isn't valid JSON
        for json in [#"[{"id": 1}]"#, #""items""#, "42", "null", "{not json"] {
            droppedEntries = []

            // When it's decoded
            // Then it fails just like a plain decode, and nothing is reported
            XCTAssertThrowsError(try decode(Root.self, json, lossyArrays: [Self.rootItems]), json) { error in
                XCTAssertEqual(String(describing: error), String(describing: plainDecodeError(Root.self, json)), json)
            }
            XCTAssertTrue(droppedEntries.isEmpty, json)
        }
    }

    func testNoFailuresEqualsPlainDecode() throws {
        // Given JSON where every entry decodes
        let json = #"{"parent": {"items": [{"id": 1}, {"id": 2}]}, "other": [{"id": 3}]}"#

        // When it's decoded with the nested array marked lossy
        let root = try decode(NestedRoot.self, json, lossyArrays: [Self.nestedItems])

        // Then it matches a plain decode, and nothing is reported
        XCTAssertEqual(root, try StripeJSONDecoder().decode(NestedRoot.self, from: Data(json.utf8)))
        XCTAssertTrue(droppedEntries.isEmpty)
    }

    func testMobileSessionDropsPaymentMethodEntry() throws {
        // Given a mobile_session whose middle payment method entry has an icon with an invalid scale
        let json = """
        {
          "payment_method_availability": {
            "payment_methods": [
              {"type": "card"},
              {"type": "paypal", "display": {"label": "PayPal", "icon": {"light": [{"url": "https://a", "scale": "big"}], "rendering": "original"}}},
              {"type": "klarna"}
            ],
            "link_enabled": true
          },
          "log_messages": ["hello"]
        }
        """

        // When it's decoded
        let session = try MobileSession.decode(Data(json.utf8)) { droppedEntries.append($0) }

        // Then the entry is dropped and reported, and the rest of the session is kept
        XCTAssertEqual(session.paymentMethodAvailability?.paymentMethods.map(\.type), ["card", "klarna"])
        XCTAssertEqual(session.paymentMethodAvailability?.linkEnabled, true)
        XCTAssertEqual(session.logMessages, ["hello"])
        XCTAssertEqual(droppedEntrySummaries, [.init(key: "payment_method_availability.payment_methods", index: 1)])
    }

    // MARK: - Helpers

    private func decodeExistential(_ type: Decodable.Type, _ json: String, lossyArray: LossyJSONDecoding.LossyArray) throws -> Any {
        try decode(type, json, lossyArrays: [lossyArray])
    }

    /// The error a plain decode of `json` as `type` throws.
    private func plainDecodeError(_ type: Decodable.Type, _ json: String) -> Error {
        do {
            _ = try StripeJSONDecoder().decode(type, from: Data(json.utf8))
        } catch {
            return error
        }
        XCTFail("Expected a plain decode of \(json) to fail")
        return NSError(domain: "LossyJSONDecodingTests", code: 0)
    }
}
