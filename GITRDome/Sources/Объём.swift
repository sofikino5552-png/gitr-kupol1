// ============================================================
// Объём.swift — купол становится пространством
// ============================================================
// Плоская сфера даёт правильный поворот и никакого параллакса:
// шагнёшь вбок — фон не шелохнётся, потому что двигать нечего.
//
// Здесь сфера перестаёт быть сферой. Каждая её точка отодвигается
// или придвигается по карте глубины, которую ComfyUI посчитал
// Depth Anything V2 и положил рядом с панорамой файлом depth.png.
// Получается рельеф: деревья впереди, просвет между ними дальше,
// небо на самом краю. Шаг вбок — и ближние стволы уезжают быстрее
// дальних. Это и есть параллакс.
//
// Честно про предел способа. Это 2.5D, а не настоящая геометрия:
// у листа есть лицо и нет обратной стороны. На резком перепаде
// глубины — край ствола против неба — сетка тянется резиновой
// перемычкой. Лечится не кодом, а сдержанностью: небольшой объём
// выглядит правдоподобнее большого. Ручка ГЛУБИНА для того и есть.
// ============================================================

import SceneKit
import UIKit

enum DomeMesh {

    /// Сколько долей по горизонтали и вертикали. 320×160 — это
    /// пятьдесят тысяч вершин: телефон строит их за доли секунды и
    /// потом только рисует. Мельче дробить смысла нет: карта
    /// глубины всё равно грубее.
    static let cols = 320
    static let rows = 160

    /// Построить рельефную сферу.
    ///
    /// - panorama: цвет, лента 360° по горизонтали
    /// - depth: карта глубины в тех же пропорциях, светлое = ближе
    ///          (так её отдаёт GITR_DepthSplit)
    /// - band: какую долю сферы по вертикали занимает лента
    /// - lift: подъём горизонта
    /// - amount: сила рельефа, 0 = обычная сфера
    /// - radius: базовый радиус
    static func build(panorama: UIImage,
                      depth: UIImage?,
                      band: Double,
                      lift: Double,
                      amount: Double,
                      radius: Double = 50) -> SCNGeometry? {

        // Глубину читаем в мелкую серую сетку: точность карты и так
        // невелика, а полноразмерная выборка тормозила бы сборку.
        let d = depth.flatMap { grayGrid($0, w: cols, h: rows) }

        var verts: [SCNVector3] = []
        var norms: [SCNVector3] = []
        var uvs: [CGPoint] = []
        verts.reserveCapacity((cols + 1) * (rows + 1))

        let k = max(0.05, band)

        for r in 0...rows {
            // v идёт по сфере от полюса к полюсу
            let v = Double(r) / Double(rows)
            let theta = v * Double.pi                    // 0 — зенит

            // Координата в ленте. За её пределами тянем крайнюю
            // строку — то же, что wrapT = .clamp у плоского купола.
            let tv = min(max((v - 0.5 + lift) / k + 0.5, 0), 1)

            for c in 0...cols {
                let u = Double(c) / Double(cols)
                let phi = u * 2 * Double.pi

                // Направление из центра
                let sx = sin(theta) * cos(phi)
                let sy = cos(theta)
                let sz = sin(theta) * sin(phi)

                // Рельеф. Светлое в карте = ближе, значит меньше радиус.
                var rr = radius
                if let d {
                    let gx = min(c, cols - 1), gy = min(Int(tv * Double(rows - 1)), rows - 1)
                    let near = Double(d[gy * cols + gx]) / 255.0     // 1 = близко
                    rr = radius * (1.0 - amount * near)
                }

                verts.append(SCNVector3(Float(sx * rr), Float(sy * rr), Float(sz * rr)))
                // Нормали внутрь: смотрим на сферу изнутри.
                norms.append(SCNVector3(Float(-sx), Float(-sy), Float(-sz)))
                uvs.append(CGPoint(x: u, y: tv))
            }
        }

        // Треугольники. Обход намеренно такой, чтобы лицевая сторона
        // смотрела внутрь — снаружи эту геометрию никто не увидит.
        var idx: [Int32] = []
        idx.reserveCapacity(cols * rows * 6)
        let stride = cols + 1
        for r in 0..<rows {
            for c in 0..<cols {
                let a = Int32(r * stride + c)
                let b = Int32(r * stride + c + 1)
                let e = Int32((r + 1) * stride + c)
                let f = Int32((r + 1) * stride + c + 1)
                idx += [a, e, b,  b, e, f]
            }
        }

        let g = SCNGeometry(
            sources: [
                SCNGeometrySource(vertices: verts),
                SCNGeometrySource(normals: norms),
                SCNGeometrySource(textureCoordinates: uvs),
            ],
            elements: [
                SCNGeometryElement(indices: idx, primitiveType: .triangles)
            ])

        let m = SCNMaterial()
        m.lightingModel = .constant
        m.isDoubleSided = true          // на резких перепадах спасает от дыр
        m.diffuse.contents = panorama
        m.diffuse.wrapS = .repeat       // по горизонтали замкнуто — здесь и нужен шов
        m.diffuse.wrapT = .clamp
        g.materials = [m]
        return g
    }

    // ---- карта глубины в серую сетку --------------------------
    private static func grayGrid(_ img: UIImage, w: Int, h: Int) -> [UInt8]? {
        guard let cg = img.cgImage else { return nil }
        var buf = [UInt8](repeating: 0, count: w * h)
        guard let ctx = CGContext(data: &buf, width: w, height: h,
                                  bitsPerComponent: 8, bytesPerRow: w,
                                  space: CGColorSpaceCreateDeviceGray(),
                                  bitmapInfo: CGImageAlphaInfo.none.rawValue)
        else { return nil }
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
        return buf
    }
}
