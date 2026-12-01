//
//  LossyJSONDecoding.swift
//  StripePaymentSheet
//

import Foundation
@_spi(InternalOnlyAPI) import StripeCore

/// Decodes JSON where some arrays drop entries that don't decode instead of failing the whole value.
enum LossyJSONDecoding {
    /// An array, found by its JSON key path from the root, whose entries decode one at a time.
    struct LossyArray {
        let keyPath: [String]
        let elementType: Decodable.Type
    }

    /// An array entry that didn't decode and was dropped.
    struct DroppedEntry {
        /// The array's JSON key path joined with ".", such as `payment_method_availability.payment_methods`.
        let key: String
        /// The entry's index in the array as received.
        let index: Int
        let error: Error
    }

    /// Decodes `data` as `type`. First, for each of `lossyArrays`, it decodes every entry on its own, removes the
    /// entries that fail and passes each one to `onDroppedEntry`. Then it decodes the rest as `type`.
    /// A lossy array that's missing, null or not an array, or whose parent isn't an object, is left as is, so the
    /// final decode handles it as usual. Errors from the final decode are thrown.
    static func decode<T: Decodable>(
        _ type: T.Type,
        from data: Data,
        decoder: StripeJSONDecoder,
        lossyArrays: [LossyArray],
        onDroppedEntry: (DroppedEntry) -> Void
    ) throws -> T {
        guard
            !lossyArrays.isEmpty,
            let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else {
            return try decoder.decode(type, from: data)
        }
        var filteredRoot = root
        var didDropEntry = false
        for lossyArray in lossyArrays {
            filteredRoot = filter(
                filteredRoot,
                keyPath: lossyArray.keyPath[...],
                lossyArray: lossyArray,
                decoder: decoder
            ) { droppedEntry in
                didDropEntry = true
                onDroppedEntry(droppedEntry)
            }
        }
        guard didDropEntry else {
            // Nothing changed, so decode the original bytes.
            return try decoder.decode(type, from: data)
        }
        return try decoder.decode(type, from: JSONSerialization.data(withJSONObject: filteredRoot))
    }

    /// Returns `object` with the array at `keyPath` replaced by its entries that decode as `lossyArray.elementType`,
    /// or `object` unchanged if there's no array there.
    private static func filter(
        _ object: [String: Any],
        keyPath: ArraySlice<String>,
        lossyArray: LossyArray,
        decoder: StripeJSONDecoder,
        onDroppedEntry: (DroppedEntry) -> Void
    ) -> [String: Any] {
        guard let key = keyPath.first, let value = object[key] else {
            return object
        }
        var object = object
        if keyPath.count > 1 {
            guard let child = value as? [String: Any] else {
                return object
            }
            object[key] = filter(
                child,
                keyPath: keyPath.dropFirst(),
                lossyArray: lossyArray,
                decoder: decoder,
                onDroppedEntry: onDroppedEntry
            )
            return object
        }
        guard let entries = value as? [Any] else {
            return object
        }
        var keptEntries: [Any] = []
        keptEntries.reserveCapacity(entries.count)
        for (index, entry) in entries.enumerated() {
            do {
                let entryData = try JSONSerialization.data(withJSONObject: entry, options: .fragmentsAllowed)
                _ = try decoder.decode(lossyArray.elementType, from: entryData)
                keptEntries.append(entry)
            } catch {
                onDroppedEntry(
                    DroppedEntry(key: lossyArray.keyPath.joined(separator: "."), index: index, error: error)
                )
            }
        }
        object[key] = keptEntries
        return object
    }
}
