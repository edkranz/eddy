import SwiftUI

/// Text field bound to an optional number, drawn as a Grey Ledger input: `data` type on a `field` face over a 1 pt
/// underline (a raised face on the inverse current set). Keeps its own text while typing so partial input
/// like "62." is not reformatted, and writes the parsed value on every change. While it has focus the value written
/// back (`initial`, maybe rounded: "62.55" shows as "62.6") never replaces what is being typed; it shows once focus leaves.
/// Focus puts the cursor after the last character, wherever the tap landed, so the next digit extends the value.
struct NumericField: View {
    let placeholder: String
    let initial: String
    let keyboard: UIKeyboardType
    let onChange: (String) -> Void
    @State private var text: String
    @State private var selection: TextSelection?
    @FocusState private var focused: Bool

    init(placeholder: String, initial: String, keyboard: UIKeyboardType = .decimalPad, onChange: @escaping (String) -> Void) {
        self.placeholder = placeholder
        self.initial = initial
        self.keyboard = keyboard
        self.onChange = onChange
        _text = State(initialValue: initial)
    }

    @Environment(\.eddyPalette) private var palette
    /// On the live workout's current set (an inverse row): paper text and underline.
    @Environment(\.eddyOnInverse) private var onInverse
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let fg = onInverse ? palette.inverseFg : palette.ink
        TextField(text: $text, selection: $selection, prompt: Text(placeholder).foregroundStyle(onInverse ? palette.inverseFg.opacity(0.7) : palette.ink2)) {
            Text(placeholder)
        }
            .keyboardType(keyboard)
            .focused($focused)
            .multilineTextAlignment(.center)
            .textFieldStyle(.plain)
            .font(.eddy(.data))
            .foregroundStyle(fg)
            .padding(.vertical, 6)
            .background(onInverse ? palette.inverseRaised : palette.field)
            .overlay(alignment: .bottom) {
                Rectangle().fill(onInverse ? palette.inverseFg.opacity(0.6) : palette.ink2).frame(height: 1)
            }
            // Accessibility sizes: as wide as it is given, so "102.5" is not clipped at 80 pt.
            .frame(minWidth: 52, maxWidth: typeSize.isAccessibilitySize ? .infinity : 80, minHeight: EddyLayout.minTap)
            .onChange(of: text) { _, new in onChange(new) }
            .onChange(of: initial) { _, new in
                if !focused, Self.parse(new) != Self.parse(text) { text = new }
            }
            .onChange(of: focused) { _, isFocused in
                if isFocused {
                    selection = Self.cursorAtEnd(of: text)
                } else if Self.parse(initial) != Self.parse(text) {
                    text = initial
                }
            }
    }

    /// An insertion point after the last character.
    static func cursorAtEnd(of text: String) -> TextSelection {
        TextSelection(insertionPoint: text.endIndex)
    }

    /// Accepts "62.5" and "62,5". Rejects what no field means and what would trap when made an Int later: "nan",
    /// "inf", "1e400", and magnitudes past a billion (19 nines typed into reps).
    static func parse(_ s: String) -> Double? {
        guard let value = Double(s.replacingOccurrences(of: ",", with: ".").trimmingCharacters(in: .whitespaces)),
              value.isFinite, abs(value) <= 1_000_000_000 else { return nil }
        return value
    }
}

/// Weight input in the user's unit; stores kg.
struct WeightField: View {
    let label: String
    @Binding var kg: Double?
    let formatter: UnitFormatter
    var body: some View {
        NumericField(placeholder: label, initial: formatter.inputString(kg: kg)) { text in
            kg = NumericField.parse(text).map(formatter.kg(fromInput:))
        }
    }
}

struct IntField: View {
    let label: String
    @Binding var value: Int?
    var body: some View {
        NumericField(placeholder: label, initial: value.map(String.init) ?? "", keyboard: .numberPad) { text in
            value = NumericField.parse(text).flatMap(Int.init(safely:))
        }
    }
}

struct DoubleField: View {
    let label: String
    @Binding var value: Double?
    var body: some View {
        NumericField(placeholder: label, initial: value.map { UnitFormatter.trim($0) } ?? "") { text in
            value = NumericField.parse(text)
        }
    }
}
