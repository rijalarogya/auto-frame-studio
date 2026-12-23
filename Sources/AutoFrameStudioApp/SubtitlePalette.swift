import AppKit
import SwiftUI

private extension NSColor {
  static func fromHex(_ text: String) -> NSColor? {
    var digits = text.trimmingCharacters(in: .whitespacesAndNewlines)
    if digits.first == "#" { digits.removeFirst() }
    guard digits.allSatisfy({ $0.isASCII && $0.isHexDigit }) else { return nil }
    if digits.count == 3 { digits = digits.map { "\($0)\($0)" }.joined() }
    guard digits.count == 6, let rgb = Int(digits, radix: 16) else { return nil }
    return NSColor(srgbRed: CGFloat(rgb >> 16) / 255, green: CGFloat(rgb >> 8 & 255) / 255,
                   blue: CGFloat(rgb & 255) / 255, alpha: 1)
  }

  var hex: String {
    "#" + [redComponent, greenComponent, blueComponent].map {
      String(format: "%02X", Int((min(1, max(0, $0)) * 255).rounded()))
    }.joined()
  }
}

struct SubtitleColorButton: View {
  let name: String
  let hex: String
  let select: (String) -> Void
  @State private var open = false
  @State private var sampler: NSColorSampler?

  var body: some View {
    Button { open.toggle() } label: {
      HStack {
        Text(name)
        Spacer()
        RoundedRectangle(cornerRadius: 6)
          .fill(Color(nsColor: .fromHex(hex) ?? .white))
          .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(.white.opacity(0.25)))
          .frame(width: 40, height: 24)
      }.frame(height: 30).contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .accessibilityValue(hex)
    .popover(isPresented: $open, arrowEdge: .leading) {
      SubtitlePalette(name: name, initial: hex, select: select) {
        open = false
        // Keep the sampler alive outside the popover while the user picks a pixel.
        DispatchQueue.main.async {
          let picker = NSColorSampler()
          sampler = picker
          picker.show { color in
            let value = color?.usingColorSpace(.sRGB)?.hex
            Task { @MainActor in
              sampler = nil
              if let value { select(value) }
            }
          }
        }
      }
    }
  }
}

struct SubtitlePalette: View {
  let name: String
  let select: (String) -> Void
  let sample: () -> Void
  @AppStorage("subtitleSavedColors") private var storage = ""
  @State private var hue: CGFloat
  @State private var saturation: CGFloat
  @State private var brightness: CGFloat
  @State private var code: String
  @FocusState private var typing: Bool

  init(name: String, initial: String, select: @escaping (String) -> Void, sample: @escaping () -> Void) {
    self.name = name
    self.select = select
    self.sample = sample
    let rgb = NSColor.fromHex(initial) ?? NSColor(srgbRed: 1, green: 1, blue: 1, alpha: 1)
    _hue = State(initialValue: rgb.hueComponent)
    _saturation = State(initialValue: rgb.saturationComponent)
    _brightness = State(initialValue: rgb.brightnessComponent)
    _code = State(initialValue: rgb.hex)
  }

  private var saved: [String] { storage.split(separator: ",").map(String.init) }
  private var current: NSColor {
    NSColor(colorSpace: .sRGB, hue: hue, saturation: saturation, brightness: brightness, alpha: 1)
  }

  private func choose(_ value: String) {
    guard let rgb = NSColor.fromHex(value) else { return }
    if rgb.saturationComponent > 0 { hue = rgb.hueComponent }
    saturation = rgb.saturationComponent
    brightness = rgb.brightnessComponent
    code = rgb.hex
    select(code)
  }

  private func drag(_ size: CGSize, hueOnly: Bool) -> some Gesture {
    DragGesture(minimumDistance: 0).onChanged { event in
      typing = false
      let x = min(1, max(0, event.location.x / size.width))
      if hueOnly {
        hue = x
        if saturation == 0 || brightness == 0 {
          saturation = 1
          brightness = 1
        }
      } else {
        saturation = x
        brightness = min(1, max(0, 1 - event.location.y / size.height))
      }
      code = current.hex
    }.onEnded { _ in
      // A drag creates one undo step and one full-resolution preview rebuild.
      select(current.hex)
    }
  }

  private var spectrum: some View {
    GeometryReader { area in
      ZStack {
        LinearGradient(colors: [.white, Color(hue: hue, saturation: 1, brightness: 1)],
                       startPoint: .leading, endPoint: .trailing)
        LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom)
      }
      .clipShape(RoundedRectangle(cornerRadius: 9))
      .overlay {
        Circle().stroke(.white, lineWidth: 2).shadow(radius: 2)
          .frame(width: 13, height: 13)
          .position(x: saturation * area.size.width, y: (1 - brightness) * area.size.height)
      }
      .contentShape(Rectangle()).gesture(drag(area.size, hueOnly: false))
    }.frame(height: 136)
  }

  private var hueStrip: some View {
    GeometryReader { area in
      Capsule().fill(LinearGradient(colors: (0...6).map {
        Color(hue: Double($0) / 6, saturation: 1, brightness: 1)
      }, startPoint: .leading, endPoint: .trailing))
      .frame(height: 12).frame(height: area.size.height)
      .overlay {
        Circle().fill(Color(hue: hue, saturation: 1, brightness: 1))
          .overlay(Circle().stroke(.white, lineWidth: 2)).shadow(radius: 2)
          .frame(width: 16, height: 16).position(x: hue * area.size.width, y: area.size.height / 2)
      }
      .contentShape(Rectangle()).gesture(drag(area.size, hueOnly: true))
    }.frame(height: 22)
  }

  private func swatch(_ value: String) -> some View {
    Button { choose(value) } label: {
      RoundedRectangle(cornerRadius: 7)
        .fill(Color(nsColor: .fromHex(value) ?? .white))
        .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(.white.opacity(0.22)))
        .overlay {
          if current.hex == value {
            Image(systemName: "checkmark").font(.caption.bold())
              .foregroundStyle(.white).shadow(color: .black, radius: 2)
          }
        }
        .frame(maxWidth: .infinity).frame(height: 29).contentShape(Rectangle())
    }.buttonStyle(.plain).help(value).accessibilityLabel(value)
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      Text(name).font(.headline)
      spectrum
      hueStrip
      HStack(spacing: 10) {
        RoundedRectangle(cornerRadius: 6).fill(Color(nsColor: current))
          .frame(width: 32, height: 32).overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(.white.opacity(0.2)))
        TextField("#RRGGBB", text: $code)
          .textFieldStyle(.plain).font(.system(.body, design: .monospaced))
          .padding(.horizontal, 10).frame(height: 32)
          .background(.black.opacity(0.25), in: RoundedRectangle(cornerRadius: 6))
          .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(
            NSColor.fromHex(code) == nil ? AppTheme.danger : (typing ? AppTheme.accent : AppTheme.border)))
          .focused($typing).accessibilityLabel("Hex color")
          .onChange(of: code) { _, text in
            let digits = text.trimmingCharacters(in: .whitespacesAndNewlines)
            if typing, digits.count == (digits.hasPrefix("#") ? 7 : 6), NSColor.fromHex(text) != nil {
              choose(text)
            }
          }
          .onSubmit { choose(code) }
          .onChange(of: typing) { _, active in
            if !active { code = current.hex }
          }
        Button(action: sample) {
          Image(systemName: "eyedropper").frame(width: 32, height: 32)
            .background(AppTheme.surfaceHover, in: RoundedRectangle(cornerRadius: 6))
            .contentShape(Rectangle())
        }.buttonStyle(.plain).help("Pick from screen").accessibilityLabel("Pick from screen")
      }
      Text("Suggested").foregroundStyle(AppTheme.textSecondary)
      HStack(spacing: 8) {
        ForEach(["#FFFFFF", "#C8E94A", "#FFD65A", "#54C9FF", "#FF709C"], id: \.self) { value in
          swatch(value)
        }
      }
      HStack {
        Text("Saved").foregroundStyle(AppTheme.textSecondary)
        Spacer()
        let exists = saved.contains(current.hex)
        Button {
          let value = current.hex
          storage = (exists ? saved.filter { $0 != value } : [value] + saved).joined(separator: ",")
        } label: {
          Label(exists ? "Remove" : "Save color", systemImage: exists ? "minus" : "plus")
            .foregroundStyle(AppTheme.accent).frame(height: 26).contentShape(Rectangle())
        }.buttonStyle(.plain)
      }
      if !saved.isEmpty {
        ScrollView {
          LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 5), spacing: 8) {
            ForEach(saved, id: \.self) { value in swatch(value) }
          }
        }.frame(height: saved.count > 5 ? 66 : 29)
      }
    }
    .padding(18).frame(width: 286).preferredColorScheme(.dark)
  }
}
