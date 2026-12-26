import SwiftUI
import ParsecSDK

struct HUDItem: Codable, Equatable {
    var label = ""
    var x: Double?
    var y: Double?
    var size = 1.0
    var opacity = 1.0
    var color = 0
    var round = false
    var removed = false
    var action = 0
    var mode = "Mantener"
    var secondary = 0

    static let colors: [UIColor] = [.black, .systemIndigo, .systemTeal, .systemRed, .systemOrange, .systemBlue]
    static let keys: [Int: String] = [
        -1: "Clic izquierdo", -2: "Clic central", -3: "Clic derecho", -4: "Ratón X1", -5: "Ratón X2",
        -6: "Rueda arriba", -7: "Rueda abajo",
        4: "A",
        5: "B",
        6: "C",
        7: "D",
        8: "E",
        9: "F",
        10: "G",
        11: "H",
        12: "I",
        13: "J",
        14: "K",
        15: "L",
        16: "M",
        17: "N",
        18: "O",
        19: "P",
        20: "Q",
        21: "R",
        22: "S",
        23: "T",
        24: "U",
        25: "V",
        26: "W",
        27: "X",
        28: "Y",
        29: "Z",
        30: "1",
        31: "2",
        32: "3",
        33: "4",
        34: "5",
        35: "6",
        36: "7",
        37: "8",
        38: "9",
        39: "0",
        40: "ENTER",
        41: "ESCAPE",
        42: "BACKSPACE",
        43: "TAB",
        44: "SPACE",
        45: "MINUS",
        46: "EQUALS",
        47: "LBRACKET",
        48: "RBRACKET",
        49: "BACKSLASH",
        51: "SEMICOLON",
        52: "APOSTROPHE",
        53: "BACKTICK",
        54: "COMMA",
        55: "PERIOD",
        56: "SLASH",
        57: "CAPSLOCK",
        58: "F1",
        59: "F2",
        60: "F3",
        61: "F4",
        62: "F5",
        63: "F6",
        64: "F7",
        65: "F8",
        66: "F9",
        67: "F10",
        68: "F11",
        69: "F12",
        70: "PRINTSCREEN",
        71: "SCROLLLOCK",
        72: "PAUSE",
        73: "INSERT",
        74: "HOME",
        75: "PAGEUP",
        76: "DELETE",
        77: "END",
        78: "PAGEDOWN",
        79: "RIGHT",
        80: "LEFT",
        81: "DOWN",
        82: "UP",
        83: "NUMLOCK",
        84: "KP_DIVIDE",
        85: "KP_MULTIPLY",
        86: "KP_MINUS",
        87: "KP_PLUS",
        88: "KP_ENTER",
        89: "KP_1",
        90: "KP_2",
        91: "KP_3",
        92: "KP_4",
        93: "KP_5",
        94: "KP_6",
        95: "KP_7",
        96: "KP_8",
        97: "KP_9",
        98: "KP_0",
        99: "KP_PERIOD",
        101: "APPLICATION",
        104: "F13",
        105: "F14",
        106: "F15",
        107: "F16",
        108: "F17",
        109: "F18",
        110: "F19",
        118: "MENU",
        127: "MUTE",
        128: "VOLUMEUP",
        129: "VOLUMEDOWN",
        224: "LCTRL",
        225: "LSHIFT",
        226: "LALT",
        227: "LGUI",
        228: "RCTRL",
        229: "RSHIFT",
        230: "RALT",
        231: "RGUI",
        258: "AUDIONEXT",
        259: "AUDIOPREV",
        260: "AUDIOSTOP",
        261: "AUDIOPLAY",
        262: "AUDIOMUTE",
        263: "MEDIASELECT",
    ]
    static let choices = keys.keys.sorted()
    static let defaults: [String] = [
        "ESC", "›", "ALT", "H", "CTRL", "F", "MIRA", "ATQ", "E", "SPACE", "Joystick",
        "1", "2", "3", "4", "5", "6", "7", "8",
        "F1", "F2", "F3", "F4", "F5", "F6", "F7", "F8", "F9", "F10", "F11", "F12"
    ]

    func frame(_ base: CGRect, in area: CGSize) -> CGRect {
        let w = min(area.width, base.width * size)
        let h = min(area.height, base.height * size)
        let cx = (x.map { $0 * area.width } ?? base.midX)
        let cy = (y.map { $0 * area.height } ?? base.midY)
        return CGRect(x: min(area.width - w, max(0, cx - w / 2)),
                      y: min(area.height - h, max(0, cy - h / 2)), width: w, height: h)
    }
}

struct HUDDesign: Codable, Equatable {
    var items: [String: HUDItem] = [:]
    var extras: [String] = []
    static let key = "gaming.hud.v1"

    static func load() -> Self {
        guard let data = UserDefaults.standard.data(forKey: key),
              let design = try? JSONDecoder().decode(Self.self, from: data) else { return Self() }
        return design
    }

    func save() {
        if let data = try? JSONEncoder().encode(self) { UserDefaults.standard.set(data, forKey: Self.key) }
    }
}

struct HUDEditor: View {
    let close: () -> Void
    @State private var draft = HUDDesign.load()
    @State private var selected = "MIRA"
    @State private var inspecting = false
    @AppStorage("hud.editor.locked") private var locked = false
    @State private var restoring = false
    @State private var dragOrigin: CGPoint?
    @State private var dragging: String?

    private var ids: [String] { HUDItem.defaults + draft.extras }
    private var current: Binding<HUDItem> {
        let id = selected
        return Binding(get: { draft.items[id] ?? HUDItem() }, set: { draft.items[id] = $0 })
    }

    var body: some View {
        GeometryReader { geo in
            let layout = HUDLayout(size: geo.size, right: SettingsHandler.touchHUDJoystickSide == "right")
            ZStack {
                Color.black.opacity(0.78).ignoresSafeArea()
                ForEach(ids, id: \.self) { id in
                    let item = draft.items[id] ?? HUDItem()
                    if !item.removed {
                        control(id, item, layout, geo.size)
                    }
                }
                toolbar
                    .frame(maxHeight: .infinity, alignment: .top)
                    .padding(.top, layout.functions.last!.maxY + 4)
                    .opacity(dragging == nil ? 1 : 0)
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .clipped()
        }
        .foregroundColor(.white)
        .tint(.hudAccent)
        .sheet(isPresented: $inspecting) { inspector }
        .alert("¿Restaurar el HUD original?", isPresented: $restoring) {
            Button("Restaurar", role: .destructive) { draft = HUDDesign(); selected = "MIRA" }
            Button("Cancelar", role: .cancel) {}
        }
    }

    private func control(_ id: String, _ item: HUDItem, _ layout: HUDLayout, _ area: CGSize) -> some View {
        let base = draft.extras.contains(id) ? CGRect(x: area.width / 2 - 26, y: area.height / 2 - 26, width: 52, height: 52) : layout.editorFrame(id)
        let rect = item.frame(base, in: area)
        let shape = RoundedRectangle(cornerRadius: item.round || id == "Joystick" ? rect.height / 2 : 12)
        return Text(item.label.isEmpty ? id : item.label)
            .font(.caption.bold()).lineLimit(1).minimumScaleFactor(0.5)
            .frame(width: rect.width, height: rect.height)
            .background(Color(uiColor: HUDItem.colors[item.color]).opacity(0.75), in: shape)
            .overlay(shape.stroke(selected == id ? Color.hudAccent : .white.opacity(0.6), lineWidth: selected == id ? 3 : 1))
            .opacity(item.opacity)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .global)
                .onChanged { drag in
                    guard !locked else { return }
                    selected = id
                    if dragging == nil { dragging = id; dragOrigin = CGPoint(x: rect.midX, y: rect.midY) }
                    guard let origin = dragOrigin, dragging == id, area.width > 0, area.height > 0,
                          abs(drag.translation.width) + abs(drag.translation.height) > 3 else { return }
                    var moved = item
                    moved.x = min(1, max(0, (origin.x + drag.translation.width) / area.width))
                    moved.y = min(1, max(0, (origin.y + drag.translation.height) / area.height))
                    draft.items[id] = moved
                }
                .onEnded { _ in dragging = nil; dragOrigin = nil })
            .position(x: rect.midX, y: rect.midY)
            .zIndex(id == selected ? 1 : 0)
    }

    private var toolbar: some View {
        HStack(spacing: 0) {
            Button(action: close) { Image(systemName: "xmark").frame(width: 40, height: 44) }
                .accessibilityLabel("Cancelar")
            Menu {
                ForEach(ids, id: \.self) { id in
                    let item = draft.items[id] ?? HUDItem()
                    Button((item.removed ? "+ " : "") + (item.label.isEmpty ? id : item.label)) {
                        selected = id
                        inspecting = true
                    }
                }
            } label: { Image(systemName: "list.bullet").frame(width: 38, height: 44) }
            .disabled(locked)
            Button {
                let id = UUID().uuidString
                draft.extras.append(id)
                draft.items[id] = HUDItem(label: "Q", x: 0.5, y: 0.5, action: 20)
                selected = id
                inspecting = true
            } label: { Image(systemName: "plus").frame(width: 38, height: 44) }
            .disabled(locked).accessibilityLabel("Añadir botón")
            Button { inspecting = true } label: {
                Image(systemName: "slider.horizontal.3").frame(width: 38, height: 44)
            }.disabled(locked).accessibilityLabel("Editar selección")
            Button { locked.toggle() } label: {
                Image(systemName: locked ? "lock.fill" : "lock.open").frame(width: 38, height: 44)
            }
            Button { restoring = true } label: {
                Image(systemName: "arrow.counterclockwise").frame(width: 38, height: 44)
            }.disabled(locked).accessibilityLabel("Restaurar")
            Button("Guardar") { draft.save(); SettingsHandler.touchHUDEnabled = true; close() }.padding(.horizontal, 8)
        }
        .font(.subheadline.bold())
        .minimumScaleFactor(0.7)
        .padding(.horizontal, 4)
        .background(Color(white: 0.14), in: Capsule())
        .zIndex(2)
    }

    private func actionPicker(_ title: String, _ value: Binding<Int>, allowDefault: Bool) -> some View {
        Picker(title, selection: value) {
            if allowDefault { Text(title == "Acción" ? "Original" : "Desactivado").tag(0) }
            ForEach(HUDItem.choices, id: \.self) { key in
                Text(HUDItem.keys[key]!).tag(key)
            }
        }
    }

    private var inspector: some View {
        NavigationView {
            Form {
                Section {
                    if selected != "Joystick" {
                        TextField("Nombre", text: current.label)
                        actionPicker("Acción", current.action, allowDefault: !draft.extras.contains(selected))
                        if current.wrappedValue.action != 0 {
                            Picker("Modo", selection: current.mode) {
                                ForEach(["Mantener", "Pulsar", "Alternar"], id: \.self) { Text($0) }
                            }
                        }
                        actionPicker("Doble toque", current.secondary, allowDefault: true)
                        if current.wrappedValue.secondary != 0 {
                            Text("El segundo toque sustituye a la acción principal. El primero se envía de inmediato.").font(.footnote)
                        }
                        Toggle("Redondeado", isOn: current.round)
                        HStack {
                            ForEach(HUDItem.colors.indices, id: \.self) { index in
                                Button { current.color.wrappedValue = index } label: {
                                    Circle().fill(Color(uiColor: HUDItem.colors[index])).frame(width: 30, height: 30)
                                        .overlay(Circle().stroke(index == current.wrappedValue.color ? Color.hudAccent : .gray))
                                }.buttonStyle(.plain)
                            }
                        }
                    }
                    Text("Tamaño · \(Int(current.wrappedValue.size * 100)) %")
                    Slider(value: current.size, in: 0.6...2, step: 0.05)
                    Text("Opacidad · \(Int(current.wrappedValue.opacity * 100)) %")
                    Slider(value: current.opacity, in: 0.15...1, step: 0.05)
                    if !draft.extras.contains(selected) {
                        Button("Restaurar control original") { draft.items[selected] = nil }
                    }
                    Button("Restablecer posición") { current.x.wrappedValue = nil; current.y.wrappedValue = nil }
                    Button(current.wrappedValue.removed ? "Recuperar" : "Eliminar", role: .destructive) {
                        if draft.extras.contains(selected) {
                            draft.extras.removeAll { $0 == selected }
                            draft.items[selected] = nil
                            selected = "MIRA"
                        } else { current.removed.wrappedValue.toggle() }
                        inspecting = false
                    }
                }
            }
            .navigationTitle(draft.extras.contains(selected) ? "Botón" : selected)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Listo") { inspecting = false } }
        }
        .navigationViewStyle(.stack)
        .preferredColorScheme(.dark)
        .tint(.hudAccent)
    }
}

extension HUDLayout {
    func editorFrame(_ id: String) -> CGRect {
        if id == "Joystick" { return stick }
        if id == "ESC" { return functions[0] }
        if id == "›" { return functions[13] }
        if let i = Int(id), (1...8).contains(i) { return spells[i - 1] }
        if id.hasPrefix("F"), let i = Int(id.dropFirst()), (1...12).contains(i) { return functions[i] }
        if let i = ["ALT","H","CTRL","F","MIRA","ATQ","E","SPACE"].firstIndex(of: id) { return actions[i] }
        return CGRect(x: 0, y: 0, width: 52, height: 52)
    }
}

struct GamingOptions: View {
    @AppStorage("hud.floating") private var floating = false
    @AppStorage("hud.camera") private var camera = false
    @AppStorage("hud.gyro") private var gyro = false
    @AppStorage("hud.haptics") private var haptics = false
    @AppStorage("hud.run") private var run = false
    @AppStorage("hud.aimSpeed") private var speed = 1.0

    var body: some View {
        VStack(spacing: 14) {
            Toggle("Joystick flotante", isOn: $floating)
            Toggle("Vibración al pulsar", isOn: $haptics)
            Toggle("Avance automático · RUN", isOn: $run)
            Toggle("Zona de cámara sin clics", isOn: $camera)
            if camera { Text("En la mitad opuesta al joystick, desliza para girar.").font(.footnote) }
            Toggle("Giroscopio con MIRA", isOn: $gyro)
        }.padding(.horizontal)
        CatSlider("Sensibilidad de MIRA", value: $speed, in: 0.2...2, step: 0.05)
    }
}

private extension Color {
    static let hudAccent = Color(red: 0.82, green: 0.63, blue: 1)
}
