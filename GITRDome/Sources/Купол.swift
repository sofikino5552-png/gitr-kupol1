// ============================================================
// Купол.swift — виртуальная студия внутри телефона
// ============================================================
// Что здесь происходит, в двух предложениях.
//
// Вокруг камеры ставится огромная сфера, вывернутая наизнанку и
// обтянутая панорамой из ComfyUI. ARKit держит поворот телефона в
// пространстве, поэтому при повороте окно едет по куполу — ровно
// как world_slice в ядре, только угол приходит от гироскопа и
// камеры, а не считается сравнением яркости столбцов.
//
// Человек попадает в кадр через personSegmentation: ARKit не
// рисует виртуальное поверх людей. Это и есть кей — маску считает
// Neural Engine, в реальном времени, без BGMv2 и без плейта.
// Apple прямо называет этот режим сценарием зелёного экрана.
//
// Отличие от personSegmentationWithDepth намеренное: «с глубиной»
// пропускает человека вперёд, только если он ближе виртуального
// объекта. Наш купол в пятидесяти метрах, так что разницы почти
// нет — но на отражениях и стекле «без глубины» ведёт себя
// предсказуемее.
// ============================================================

import ARKit
import SceneKit
import SwiftUI

// ------------------------------------------------------------
// СОСТОЯНИЕ КУПОЛА. Всё, что оператор крутит, живёт здесь.
// ------------------------------------------------------------
@MainActor
final class DomeState: ObservableObject {
    /// Панорама. Пока не выбрана — купол серый, чтобы было видно,
    /// что маска работает, ещё до выбора картинки.
    @Published var panorama: UIImage? { didSet { rebuild() } }

    /// Трёхмерная сцена вместо купола. Когда она загружена,
    /// панорама и рельеф отступают: настоящая геометрия точнее
    /// любой плёнки.
    @Published var sceneNode: SCNNode? { didSet { rebuild() } }
    @Published var sceneScale: Double = 1.0 { didSet { applySceneXform() } }
    @Published var sceneHeight: Double = 0.0 { didSet { applySceneXform() } }
    @Published var flatLight = true { didSet { applyFlatLight() } }

    /// Пропускать ли человека вперёд всегда, или считаться с
    /// глубиной. Со сферой разницы нет — купол далеко. С настоящей
    /// сценой появляется выбор: «по глубине» позволяет зайти ЗА
    /// ствол, но требует, чтобы сцена стояла в настоящем масштабе.
    @Published var occludeByDepth = false

    /// Карта глубины из ComfyUI — файл depth.png рядом с панорамой.
    /// Без неё купол остаётся сферой: поворот верный, параллакса нет.
    @Published var depth: UIImage? { didSet { rebuild() } }

    /// Сила рельефа. 0 — обычная сфера. Больше 0.5 почти всегда
    /// перебор: на резких перепадах глубины сетка начинает тянуться.
    @Published var relief: Double = 0.0 { didSet { rebuild() } }

    /// Поворот купола вокруг вертикали. Ставит «перед» панорамы
    /// туда, куда смотрит камера. Аналог сброса трекера в ядре.
    @Published var yaw: Double = 0 { didSet { applyTransform() } }

    /// Какую долю сферы по вертикали занимает панорама.
    /// Панорама у нас лента (5717×1080), а не полная сфера 2:1 —
    /// без этого её растянуло бы от полюса до полюса.
    @Published var band: Double = 0.34 { didSet { rebuild() } }

    /// Подъём ленты: горизонт выше или ниже центра кадра.
    @Published var lift: Double = 0 { didSet { rebuild() } }

    /// Яркость купола. Свет в комнате и свет в панораме почти
    /// никогда не совпадают; это первая ручка, которой их сводят.
    @Published var gain: Double = 1.0 { didSet { applyGain() } }

    /// Маска включена. Выключить — увидеть чистый купол без себя,
    /// это нужно, чтобы поставить кадр.
    @Published var keying = true

    // ---- состояние сессии ----
    @Published private(set) var supported = true
    @Published private(set) var tracking = "запуск"
    @Published private(set) var note: String?

    weak var view: ARSCNView?
    private let domeNode = SCNNode()
    private var material: SCNMaterial?
    private var volumetric = false

    /// Объём доступен, только когда пришла карта глубины.
    var canBeVolumetric: Bool { depth != nil }

    // ---- сборка сферы ------------------------------------------
    func build(in view: ARSCNView) {
        self.view = view
        makeSphere()
        domeNode.renderingOrder = -100    // рисуем первым, до всего
        view.scene.rootNode.addChildNode(domeNode)
    }

    private func makeSphere() {

        // Радиус большой намеренно. Купол не должен реагировать на
        // шаги оператора: сдвиг в метр при радиусе пятьдесят даёт
        // смещение в два процента, глаз его не ловит. Настоящий
        // параллакс — это уже 3D-сцена, а не сфера.
        let sphere = SCNSphere(radius: 50)
        sphere.segmentCount = 96          // меньше — видны грани на горизонте

        let m = SCNMaterial()
        m.lightingModel = .constant       // купол сам себе свет, тени не нужны
        m.cullMode = .front               // смотрим изнутри
        m.isDoubleSided = false
        m.diffuse.wrapS = .repeat         // по горизонтали панорама замкнута
        m.diffuse.wrapT = .clamp          // сверху небо, снизу земля — тянем краем
        m.diffuse.contents = UIColor(white: 0.16, alpha: 1)
        sphere.materials = [m]
        material = m

        domeNode.geometry = sphere
    }

    /// Пересобрать купол. Пока рельеф нулевой — обычная сфера, она
    /// дешевле и на ней нет перемычек. Как только глубина есть и
    /// ручка сдвинута — строим рельефную сетку.
    private func rebuild() {
        // Трёхмерная сцена главнее: если она есть, купол не нужен.
        if let scene = sceneNode {
            domeNode.geometry = nil
            domeNode.childNodes.forEach { $0.removeFromParentNode() }
            domeNode.addChildNode(scene)
            applyFlatLight()
            applySceneXform()
            applyTransform()
            volumetric = false
            return
        }
        if !domeNode.childNodes.isEmpty {
            domeNode.childNodes.forEach { $0.removeFromParentNode() }
            makeSphere()
        }
        guard let img = panorama else { applyTexture(); return }
        if relief > 0.001, depth != nil {
            if let g = DomeMesh.build(panorama: img, depth: depth,
                                      band: band, lift: lift,
                                      amount: relief) {
                domeNode.geometry = g
                material = g.materials.first
                applyGain()
                applyTransform()
                volumetric = true
                return
            }
        }
        if volumetric { makeSphere(); volumetric = false }
        applyTexture()
        applyTransform()
    }

    private func applyTexture() {
        guard let m = material else { return }
        if let img = panorama {
            m.diffuse.contents = img
        }
        // Лента занимает середину сферы. Матрица переводит
        // координату текстуры так, что картинка садится в полосу
        // ширины band, а выше и ниже тянется крайняя строка.
        let k = max(0.05, Float(band))
        var t = SCNMatrix4MakeScale(1, 1 / k, 1)
        t = SCNMatrix4Translate(t, 0, (0.5 - 0.5 / k) - Float(lift), 0)
        m.diffuse.contentsTransform = t
        applyGain()
    }

    private func applyGain() {
        material?.multiply.contents =
            UIColor(white: CGFloat(min(max(gain, 0), 2)) / 2, alpha: 1)
    }

    private func applyTransform() {
        domeNode.eulerAngles.y = Float(yaw)
    }

    private func applySceneXform() {
        guard let n = sceneNode else { return }
        let k = Float(max(0.01, sceneScale))
        n.scale = SCNVector3(k, k, k)
        n.position = SCNVector3(0, Float(sceneHeight), 0)
    }

    private func applyFlatLight() {
        guard let n = sceneNode else { return }
        DomeScene.плоскийСвет(n, включить: flatLight)
    }

    /// Поставить сцену так, чтобы она была примерно с комнату, а не
    /// с ноготь и не с квартал. Дальше оператор доводит руками.
    func fitScene() {
        guard let n = sceneNode else { return }
        let d = DomeScene.размер(n)
        guard d > 0.0001 else { return }
        sceneScale = Double(12.0 / d)      // двенадцать метров по большей стороне
        sceneHeight = -1.4                  // пол примерно под ногами
        note = "сцена подогнана — доведите масштаб и высоту"
    }

    /// Совместить «перед» купола с тем, куда смотрит камера.
    /// То же, что сброс трекера на пульте: оператор ставит кадр и
    /// говорит «отсюда».
    func alignToCamera() {
        guard let pov = view?.pointOfView else { return }
        yaw = Double(pov.eulerAngles.y)
        note = "купол выровнен по камере"
    }

    func setSupported(_ v: Bool) { supported = v }
    func setTracking(_ v: String) { tracking = v }
    func clearNote() { note = nil }
    func setNote(_ t: String) { note = t }
}

// ------------------------------------------------------------
// AR-СЕССИЯ. Тонкая обёртка: вся работа у ARKit.
// ------------------------------------------------------------
struct DomeView: UIViewRepresentable {
    @ObservedObject var state: DomeState

    func makeUIView(context: Context) -> ARSCNView {
        let v = ARSCNView(frame: .zero)
        v.automaticallyUpdatesLighting = false
        v.rendersContinuously = true
        v.session.delegate = context.coordinator
        context.coordinator.state = state
        state.build(in: v)
        run(v)
        return v
    }

    func updateUIView(_ v: ARSCNView, context: Context) {
        // Маска включается и выключается сменой конфигурации:
        // добавить или убрать frameSemantics и перезапустить сессию.
        // Перезапуск лёгкий, положение купола от него не сбивается.
        let want: ARConfiguration.FrameSemantics = state.keying
            ? (state.occludeByDepth
               ? [.personSegmentationWithDepth] : [.personSegmentation])
            : []
        if let cfg = v.session.configuration as? ARWorldTrackingConfiguration,
           cfg.frameSemantics != want {
            run(v)
        }
    }

    private func run(_ v: ARSCNView) {
        let cfg = ARWorldTrackingConfiguration()
        cfg.planeDetection = []
        cfg.environmentTexturing = .none

        // Маска людей. Именно personSegmentation, а не …WithDepth:
        // человек должен быть впереди всегда, купол далеко.
        if state.keying {
            let режим: ARConfiguration.FrameSemantics =
                state.occludeByDepth ? .personSegmentationWithDepth
                                     : .personSegmentation
            if ARWorldTrackingConfiguration.supportsFrameSemantics(режим) {
                cfg.frameSemantics.insert(режим)
            } else {
                state.setSupported(false)
            }
        }

        // Лидар, если он есть. Пока только для устойчивости трекинга:
        // с ним ARKit меньше плывёт на ровных стенах — то самое, на
        // чём слепнет трекер ядра. Настоящий объём — следующий шаг.
        if ARWorldTrackingConfiguration.supportsSceneReconstruction(.mesh) {
            cfg.sceneReconstruction = .mesh
        }

        v.session.run(cfg, options: [.resetTracking, .removeExistingAnchors])
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    final class Coordinator: NSObject, ARSessionDelegate {
        weak var state: DomeState?

        func session(_ s: ARSession, cameraDidChangeTrackingState c: ARCamera) {
            let text: String
            switch c.trackingState {
            case .normal:            text = "трекинг в норме"
            case .notAvailable:      text = "трекинга нет"
            case .limited(let why):
                switch why {
                case .initializing:      text = "осматриваюсь"
                case .excessiveMotion:   text = "слишком резко"
                case .insufficientFeatures: text = "мало деталей вокруг"
                case .relocalizing:      text = "восстанавливаюсь"
                @unknown default:        text = "ограничен"
                }
            }
            Task { @MainActor in self.state?.setTracking(text) }
        }
    }
}
