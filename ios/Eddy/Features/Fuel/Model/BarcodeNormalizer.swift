import Foundation

/// Mirrors backend/src/foods/barcode.ts.
enum BarcodeNormalizer {
    static func normalize(_ raw: String) -> String? {
        let code = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (8...14).contains(code.count), code.allSatisfy({ $0.isASCII && $0.isNumber }) else { return nil }
        return code
    }

    /// UPC-A, EAN-13 and GTIN-14 spellings of one product compare equal without leading zeros.
    static func key(_ code: String) -> String {
        String(code.drop(while: { $0 == "0" }))
    }
}
