// ============================================================
// Пульт.swift — вход и органы управления куполом
// ============================================================
// Раскладка та же, что у эфирного пульта, и это не лень: два
// прибора одной студии должны выглядеть одинаково, иначе оператор
// их путает. Чёрная панель, узкие заглавные подписи, синий #3F8FD0.
//
// Панель прячется одним касанием: ставить кадр удобнее по чистой
// картинке, а не поверх ползунков.
// ============================================================

import ARKit
import PhotosUI
import SceneKit
import UniformTypeIdentifiers
import SwiftUI

@main
struct GITRDomeApp: App {
    var body: some Scene {
        WindowGroup { DomeRoot().preferredColorScheme(.dark) }
    }
}

// ---- цвета, общие с эфирным пультом ----
enum D {
    static let back  = Color(red: 0.043, green: 0.051, blue: 0.063)
    static let plate = Color(red: 0.078, green: 0.094, blue: 0.114)
    static let ridge = Color(red: 0.149, green: 0.173, blue: 0.204)
    static let ink   = Color(red: 0.902, green: 0.918, blue: 0.941)
    static let muted = Color(red: 0.541, green: 0.580, blue: 0.639)
    static let accent = Color(red: 0.247, green: 0.561, blue: 0.816)
    static let warn  = Color(red: 0.941, green: 0.627, blue: 0.0)

    static func caps(_ s: CGFloat, _ w: Font.Weight = .semibold) -> Font {
        .system(size: s, weight: w).width(.condensed)
    }
}

struct DomeRoot: View {
    @StateObject private var state = DomeState()
    @State private var panelOpen = true
    @State private var picking = false
    @State private var picked: PhotosPickerItem?
    @State private var pickingDepth = false
    @State private var pickedDepth: PhotosPickerItem?
    @State private var pickingScene = false

    var body: some View {
        ZStack(alignment: .bottom) {
            DomeView(state: state)
                .ignoresSafeArea()
                .onTapGesture {
                    withAnimation(.easeOut(duration: 0.18)) { panelOpen.toggle() }
                }

            VStack(spacing: 0) {
                статус
                Spacer()
                if panelOpen { панель }
            }
        }
        .background(D.back)
        .photosPicker(isPresented: $picking, selection: $picked,
                      matching: .images)
        .photosPicker(isPresented: $pickingDepth, selection: $pickedDepth,
                      matching: .images)
        .onChange(of: picked) { item in
            guard let item else { return }
            Task {
                if let d = try? await item.loadTransferable(type: Data.self),
                   let img = UIImage(data: d) { state.panorama = img }
            }
        }
        // Сцена берётся из «Файлов», а не из фотоплёнки: usdz —
        // это не картинка, и в Фото он не попадёт никогда.
        .fileImporter(isPresented: $pickingScene,
                      allowedContentTypes: сцены,
                      allowsMultipleSelection: false) { result in
            guard case .success(let urls) = result, let u = urls.first else { return }
            if let node = DomeScene.load(url: u) {
                state.sceneNode = node
                state.fitScene()
            } else {
                state.setNote("не удалось открыть сцену")
            }
        }
        .onChange(of: pickedDepth) { item in
            guard let item else { return }
            Task {
                if let d = try? await item.loadTransferable(type: Data.self),
                   let img = UIImage(data: d) { state.depth = img }
            }
        }
    }

    // ---- строка состояния сверху ------------------------------
    private var статус: some View {
        HStack(spacing: 10) {
            Circle()
                .fill(state.tracking == "трекинг в норме" ? Color.green : D.warn)
                .frame(width: 8, height: 8)
            Text(state.tracking.uppercased())
                .font(D.caps(12, .bold)).tracking(1.2)
            Spacer()
            if !state.supported {
                Text("МАСКА НЕ ПОДДЕРЖИВАЕТСЯ")
                    .font(D.caps(12, .bold)).foregroundStyle(D.warn)
            } else {
                Text(state.keying ? "КЕЙ ВКЛ" : "КЕЙ ВЫКЛ")
                    .font(D.caps(12, .bold))
                    .foregroundStyle(state.keying ? D.accent : D.muted)
            }
        }
        .foregroundStyle(D.ink)
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(.black.opacity(0.55))
        .padding(.top, 44)
    }

    // ---- панель управления ------------------------------------
    private var панель: some View {
        VStack(spacing: 12) {
            HStack(spacing: 8) {
                кнопка(state.panorama == nil ? "ВЫБРАТЬ КУПОЛ" : "СМЕНИТЬ КУПОЛ") {
                    picking = true
                }
                кнопка("ВЫРОВНЯТЬ") { state.alignToCamera() }
            }

            кнопка(state.keying ? "УБРАТЬ КЕЙ" : "ВКЛЮЧИТЬ КЕЙ",
                   активна: state.supported) {
                state.keying.toggle()
            }

            // Настоящая геометрия. Стоит выше панорамы в списке
            // намеренно: если она есть, всё остальное не нужно.
            HStack(spacing: 8) {
                кнопка(state.sceneNode == nil ? "ЗАГРУЗИТЬ 3D-СЦЕНУ"
                                              : "СМЕНИТЬ 3D-СЦЕНУ") {
                    pickingScene = true
                }
                if state.sceneNode != nil {
                    кнопка("УБРАТЬ") { state.sceneNode = nil }
                }
            }

            if state.sceneNode != nil {
                ручка("МАСШТАБ СЦЕНЫ", value: $state.sceneScale,
                      in: 0.02...40, знаков: 2)
                ручка("ВЫСОТА СЦЕНЫ", value: $state.sceneHeight,
                      in: -6...6, знаков: 2)
                кнопка("ПОДОГНАТЬ ПОД КОМНАТУ") { state.fitScene() }

                Toggle(isOn: $state.flatLight) {
                    Text("ПЛОСКИЙ СВЕТ").font(D.caps(12, .semibold))
                }
                .tint(D.accent).foregroundStyle(D.muted)

                Toggle(isOn: $state.occludeByDepth) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text("ЗАХОДИТЬ ЗА ОБЪЕКТЫ").font(D.caps(12, .semibold))
                        Text("человек прячется за геометрией по глубине")
                            .font(.system(size: 10))
                    }
                }
                .tint(D.accent).foregroundStyle(D.muted)

                Text("Сцена в usdz, usdc, obj или dae. Формат glb "
                     + "SceneKit не читает — его надо перегнать в usdz.")
                    .font(.system(size: 11))
                    .foregroundStyle(D.muted)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }

            // Глубина — отдельным файлом. ComfyUI кладёт её рядом с
            // панорамой под именем depth.png; на телефон едут обе
            // картинки, и объём собирается уже здесь.
            кнопка(state.canBeVolumetric ? "СМЕНИТЬ ГЛУБИНУ" : "ЗАГРУЗИТЬ ГЛУБИНУ") {
                pickingDepth = true
            }

            if state.canBeVolumetric {
                ручка("ГЛУБИНА", value: $state.relief, in: 0...0.6, знаков: 2)
            } else {
                Text("Без карты глубины купол — сфера: поворот верный, "
                     + "параллакса нет. Глубину печёт тот же граф ComfyUI "
                     + "рядом с панорамой, файл depth.png.")
                    .font(.system(size: 11))
                    .foregroundStyle(D.muted)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }

            ручка("ПОВОРОТ КУПОЛА", value: $state.yaw,
                  in: -Double.pi...Double.pi, знаков: 2)
            ручка("ВЫСОТА ЛЕНТЫ", value: $state.band, in: 0.1...1.0, знаков: 2)
            ручка("ГОРИЗОНТ", value: $state.lift, in: -0.3...0.3, знаков: 2)
            ручка("ЯРКОСТЬ КУПОЛА", value: $state.gain, in: 0.2...2.0, знаков: 2)

            Text("Запись — обычной записью экрана из пункта управления. "
                 + "Панель прячется касанием по картинке.")
                .font(.system(size: 11))
                .foregroundStyle(D.muted)
                .frame(maxWidth: .infinity, alignment: .leading)

            if let n = state.note {
                Text(n).font(D.caps(12)).foregroundStyle(D.accent)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .onAppear {
                        Task {
                            try? await Task.sleep(nanoseconds: 2_500_000_000)
                            state.clearNote()
                        }
                    }
            }
        }
        .padding(14)
        .background(D.plate.opacity(0.94))
        .overlay(Rectangle().frame(height: 1).foregroundStyle(D.ridge),
                 alignment: .top)
        .transition(.move(edge: .bottom))
    }

    /// Что соглашаемся открывать. usdz и usdc объявлены системой,
    /// остальное добираем по расширению — на некоторых сборках iOS
    /// типы для obj и dae не зарегистрированы, и без запасного
    /// варианта такие файлы были бы серыми и неоткрываемыми.
    private var сцены: [UTType] {
        var t: [UTType] = [.usdz]
        for id in ["com.pixar.universal-scene-description-mobile",
                   "com.pixar.universal-scene-description",
                   "public.geometry-definition-format",
                   "org.khronos.collada.digital-asset-exchange"] {
            if let u = UTType(id) { t.append(u) }
        }
        for ext in ["usdc", "usd", "obj", "dae", "abc"] {
            if let u = UTType(filenameExtension: ext) { t.append(u) }
        }
        return t.isEmpty ? [.item] : t
    }

    private func кнопка(_ t: String, активна: Bool = true,
                        _ действие: @escaping () -> Void) -> some View {
        Button(action: действие) {
            Text(t)
                .font(D.caps(15, .bold)).tracking(0.8)
                .foregroundStyle(D.ink)
                .frame(maxWidth: .infinity, minHeight: 48)
                .background(D.back)
                .overlay(RoundedRectangle(cornerRadius: 8)
                    .stroke(D.ridge, lineWidth: 1))
                .clipShape(RoundedRectangle(cornerRadius: 8))
                .opacity(активна ? 1 : 0.35)
        }
        .disabled(!активна)
    }

    private func ручка(_ имя: String, value: Binding<Double>,
                       in range: ClosedRange<Double>, знаков: Int) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(имя).font(D.caps(12, .semibold)).tracking(0.8)
                    .foregroundStyle(D.muted)
                Spacer()
                Text(String(format: "%.\(знаков)f", value.wrappedValue))
                    .font(.system(size: 14, weight: .semibold).monospacedDigit())
                    .foregroundStyle(D.accent)
            }
            Slider(value: value, in: range).tint(D.accent)
        }
    }
}
