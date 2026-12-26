// Shader effects (iOS 17). SwiftUI there runs an app's Metal function for every pixel of a view. Here
// colorEffect does so in a Metal layer over the view: the function is linked into a small shader of ours,
// written to fit the arguments the app passes. Layer and distortion effects aren't drawn: they need the
// view's own pixels while it changes, so the view stays as it is.
import Metal
import MetalKit
import QuartzCore
import SwiftUI
import UIKit

public struct ShaderLibrary: Equatable, @unchecked Sendable { let url: URL; public init(url: URL) { self.url = url }
  public static let `default` = bundle(.main)
  public static func bundle(_ b: Bundle) -> ShaderLibrary { ShaderLibrary(url: b.url(forResource: "default", withExtension: "metallib") ?? b.bundleURL) }
  public subscript(dynamicMember name: String) -> ShaderFunction { ShaderFunction(library: self, name: name) }
  public static subscript(dynamicMember n: String) -> ShaderFunction { `default`[dynamicMember: n] } }
public struct ShaderFunction: Equatable, Sendable { public var library: ShaderLibrary; public var name: String
  public func dynamicallyCall(withArguments a: [Shader.Argument]) -> Shader { Shader(function: self, arguments: a) } }
public struct Shader: Equatable, Sendable {
  public struct Argument: Equatable, @unchecked Sendable {
    enum Kind: Equatable { case numbers([Float]), list([Float]), bounds, color(Color), image(Image) }
    let kind: Kind
    public static func color(_ c: Color) -> Argument { .init(kind: .color(c)) }
    public static var boundingRect: Self { .init(kind: .bounds) }
    public static func floatArray(_ a: [Float]) -> Self { .init(kind: .list(a)) }
    public static func image(_ i: Image) -> Self { .init(kind: .image(i)) }
    @usableFromInline static func _float(_ a: Float) -> Argument { .init(kind: .numbers([a])) }
    @usableFromInline static func _float2(_ a: Float, _ b: Float) -> Argument { .init(kind: .numbers([a, b])) }
    @usableFromInline static func _float3(_ a: Float, _ b: Float, _ c: Float) -> Argument { .init(kind: .numbers([a, b, c])) }
    @usableFromInline static func _float4(_ a: Float, _ b: Float, _ c: Float, _ d: Float) -> Argument { .init(kind: .numbers([a, b, c, d])) } }
  public struct UsageType: Hashable, Sendable { let k: Int; public static let shapeStyle = UsageType(k: 0); public static let colorEffect = UsageType(k: 1); public static let distortionEffect = UsageType(k: 2); public static let layerEffect = UsageType(k: 3) }
  public var function: ShaderFunction; public var arguments: [Argument]
  public init(function: ShaderFunction, arguments: [Argument]) { self.function = function; self.arguments = arguments }
  public func compile(as t: UsageType) async throws { if t == .colorEffect { await withCheckedContinuation { c in OKProgram.of(self).whenDone { c.resume() } } } }
}

// The app's function as a finished pipeline, shared by every view that uses it. Building one takes
// up to half a second the first time, so that happens in the background.
final class OKProgram: @unchecked Sendable {
  static let device = MTLCreateSystemDefaultDevice(), queue = device?.makeCommandQueue()
  static let work = DispatchQueue(label: "com.okasi.okasikit.shaders", qos: .userInitiated)
  private static var known: [String: OKProgram] = [:]   // main thread or under the lock
  private static let lock = NSLock()
  private var waiting: [() -> ()] = [], done = false
  private(set) var pipeline: MTLRenderPipelineState?
  var failed: Bool { Self.lock.lock(); defer { Self.lock.unlock() }; return done && pipeline == nil }
  var ready: MTLRenderPipelineState? { Self.lock.lock(); defer { Self.lock.unlock() }; return pipeline }

  static func of(_ s: Shader) -> OKProgram {
    var types = "", pass = "", outer = "", at = 0, extra = 1
    for a in s.arguments {
      switch a.kind {
      case .numbers(let v):
        let t = v.count == 1 ? "float" : "float\(v.count)"
        types += "," + t; pass += ",\(t)(" + v.indices.map { "a[\(at + $0)]" }.joined(separator: ",") + ")"; at += v.count
      case .bounds: types += ",float4"; pass += ",float4(0,0,size)"
      case .color: types += ",half4"; pass += ",half4(float4(a[\(at)],a[\(at + 1)],a[\(at + 2)],a[\(at + 3)]))"; at += 4
      case .list: types += ",device const float*,int"; pass += ",l\(extra),int(a[\(at)])"; outer += ",device const float*l\(extra) [[buffer(\(extra + 1))]]"; at += 1; extra += 1
      case .image: types += ",texture2d<half>"; pass += ",t\(extra)"; outer += ",texture2d<half> t\(extra) [[texture(\(extra))]]"; extra += 1
      }
    }
    let name = s.function.name, key = s.function.library.url.path + "\n" + name + types
    lock.lock(); defer { lock.unlock() }
    if let p = known[key] { return p }
    let p = OKProgram(); known[key] = p
    let source = """
    #include <metal_stdlib>
    using namespace metal;
    struct OKVertex { float4 place [[position]]; float2 at; };
    [[visible]] half4 \(name)(float2,half4\(types));
    vertex OKVertex okVertex(uint i [[vertex_id]]) { float2 u = float2((i << 1) & 2, i & 2); OKVertex o; o.place = float4(u * float2(2, -2) + float2(-1, 1), 0, 1); o.at = u; return o; }
    fragment half4 okFragment(OKVertex in [[stage_in]], constant float2 &size [[buffer(0)]], constant float *a [[buffer(1)]], texture2d<half> view [[texture(0)]]\(outer)) {
      return \(name)(in.at * size, view.sample(sampler(filter::linear), in.at)\(pass)); }
    """
    let url = s.function.library.url
    work.async {
      var made: MTLRenderPipelineState?
      if let d = device, let theirs = (try? d.makeLibrary(URL: url))?.makeFunction(name: name), let ours = try? d.makeLibrary(source: source, options: nil) {
        let r = MTLRenderPipelineDescriptor(), l = MTLLinkedFunctions(); l.privateFunctions = [theirs]
        r.vertexFunction = ours.makeFunction(name: "okVertex"); r.fragmentFunction = ours.makeFunction(name: "okFragment"); r.fragmentLinkedFunctions = l
        r.colorAttachments[0].pixelFormat = .bgra8Unorm
        do { made = try d.makeRenderPipelineState(descriptor: r) } catch { NSLog("OKCompat16: shader %@: %@", name, "\(error)") }
      } else { NSLog("OKCompat16: shader %@ can't be used", name) }
      lock.lock(); p.pipeline = made; p.done = true; let w = p.waiting; p.waiting = []; lock.unlock()
      DispatchQueue.main.async { w.forEach { $0() } }
    }
    return p
  }
  func whenDone(_ f: @escaping () -> ()) { Self.lock.lock(); let now = done; if !now { waiting.append(f) }; Self.lock.unlock(); if now { DispatchQueue.main.async(execute: f) } }
}

final class OKShaderLayerView: UIView {
  override class var layerClass: AnyClass { CAMetalLayer.self }
  var metal: CAMetalLayer { layer as! CAMetalLayer }
  var shader: Shader?, program: OKProgram?, snapshot: ((CGSize) -> CGImage?)?, look = ""
  private var input: MTLTexture?, inputLook = "", images: [(Image, MTLTexture)] = []
  override init(frame: CGRect) {
    super.init(frame: frame)
    isUserInteractionEnabled = false; isOpaque = false; backgroundColor = .clear
    metal.device = OKProgram.device; metal.pixelFormat = .bgra8Unorm; metal.isOpaque = false; metal.framebufferOnly = true
  }
  required init?(coder: NSCoder) { nil }
  override func layoutSubviews() { super.layoutSubviews(); draw() }
  override func didMoveToWindow() { super.didMoveToWindow(); draw(); if window != nil, let f = shown { DispatchQueue.main.async(execute: f) } }
  var shown: (() -> ())?

  private func texture(_ i: CGImage?) -> MTLTexture? {
    guard let i, let d = OKProgram.device else { return nil }
    // Not MTKTextureLoader: it refuses some of the pictures SwiftUI makes.
    let w = i.width, h = i.height, t = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: w, height: h, mipmapped: false)
    guard let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue),
          let bytes = c.data, let made = d.makeTexture(descriptor: t) else { return nil }
    c.draw(i, in: CGRect(x: 0, y: 0, width: w, height: h))
    made.replace(region: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0, withBytes: bytes, bytesPerRow: w * 4)
    return made
  }
  func draw() {
    guard let shader, let state = program?.ready, let queue = OKProgram.queue, let window, bounds.width >= 1, bounds.height >= 1, window.windowScene?.activationState != .background else { return }
    let scale = window.screen.scale, size = CGSize(width: (bounds.width * scale).rounded(), height: (bounds.height * scale).rounded())
    if metal.drawableSize != size { metal.contentsScale = scale; metal.drawableSize = size }
    guard let input = read(size), let drawable = metal.nextDrawable(), let buffer = queue.makeCommandBuffer(), encode(shader, state, input, to: drawable.texture, buffer) else { return }
    buffer.present(drawable); buffer.commit()
  }
  /// The same as a picture, for a view that is itself drawn into one (`drawingGroup()`, `ImageRenderer`): that can't hold a UIKit view.
  func picture(_ points: CGSize, _ scale: CGFloat) -> CGImage? {
    guard let shader, let state = program?.ready, let queue = OKProgram.queue, let d = OKProgram.device, points.width >= 1, points.height >= 1 else { return nil }
    if bounds.size != points { bounds.size = points }
    let w = Int((points.width * scale).rounded()), h = Int((points.height * scale).rounded())
    if still?.width != w || still?.height != h {
      let t = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: w, height: h, mipmapped: false); t.usage = .renderTarget; t.storageMode = .shared
      still = d.makeTexture(descriptor: t) }
    let size = CGSize(width: w, height: h)
    if input == nil || "\(size)" + look != inputLook { DispatchQueue.main.async { if self.read(size) != nil { self.shown?() } } }   // SwiftUI can't draw one view while it updates another
    guard let still, let input, let buffer = queue.makeCommandBuffer(), encode(shader, state, input, to: still, buffer) else { return nil }
    buffer.commit(); buffer.waitUntilCompleted()
    var bytes = Data(count: w * h * 4); bytes.withUnsafeMutableBytes { still.getBytes($0.baseAddress!, bytesPerRow: w * 4, from: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0) }
    guard let from = CGDataProvider(data: bytes as CFData) else { return nil }
    return CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: w * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: [.byteOrder32Little, .init(rawValue: CGImageAlphaInfo.premultipliedFirst.rawValue)], provider: from, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
  }
  private var still: MTLTexture?
  // The colours the function is given. Drawn again only when the view changed: most just fill a shape.
  private func read(_ size: CGSize) -> MTLTexture? {
    let now = "\(size)" + look
    if input == nil || now != inputLook { input = texture(snapshot?(bounds.size)); inputLook = now }
    return input
  }
  private func encode(_ shader: Shader, _ state: MTLRenderPipelineState, _ input: MTLTexture, to target: MTLTexture, _ buffer: MTLCommandBuffer) -> Bool {
    let pass = MTLRenderPassDescriptor()
    pass.colorAttachments[0].texture = target; pass.colorAttachments[0].loadAction = .clear; pass.colorAttachments[0].storeAction = .store
    guard let e = buffer.makeRenderCommandEncoder(descriptor: pass) else { return false }
    e.setRenderPipelineState(state)
    var area = SIMD2<Float>(Float(bounds.width), Float(bounds.height)), numbers: [Float] = [], extra = 1
    e.setFragmentBytes(&area, length: 8, index: 0); e.setFragmentTexture(input, index: 0)
    for a in shader.arguments {
      switch a.kind {
      case .numbers(let v): numbers += v
      case .bounds: break
      case .color(let c):
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, o: CGFloat = 0
        UIColor(c).resolvedColor(with: traitCollection).getRed(&r, green: &g, blue: &b, alpha: &o)
        numbers += [Float(r * o), Float(g * o), Float(b * o), Float(o)]
      case .list(let v): numbers.append(Float(v.count)); e.setFragmentBuffer(OKProgram.device!.makeBuffer(bytes: v + [0], length: 4 * v.count + 4), offset: 0, index: extra + 1); extra += 1
      case .image(let i):
        if !images.contains(where: { $0.0 == i }), let t = texture(MainActor.assumeIsolatedOK { ImageRenderer(content: i).cgImage }) { images = images.suffix(3) + [(i, t)] }
        e.setFragmentTexture(images.first { $0.0 == i }?.1, index: extra); extra += 1
      }
    }
    if numbers.isEmpty { numbers = [0] }
    if numbers.count <= 1024 { e.setFragmentBytes(numbers, length: 4 * numbers.count, index: 1) } else { e.setFragmentBuffer(OKProgram.device!.makeBuffer(bytes: numbers, length: 4 * numbers.count), offset: 0, index: 1) }
    e.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3); e.endEncoding()
    return true
  }
}

struct OKShaderLayer<Content: View>: UIViewRepresentable {
  let content: Content, shader: Shader, program: OKProgram, scheme: ColorScheme, shown: () -> ()
  func makeUIView(context: Context) -> OKShaderLayerView { let v = OKShaderLayerView(); v.shown = shown; return v }
  func updateUIView(_ v: OKShaderLayerView, context: Context) {
    set(v, context.environment); v.draw()
    if program.ready == nil { program.whenDone { [weak v] in v?.draw() } }
  }
  func set(_ v: OKShaderLayerView, _ env: EnvironmentValues) {
    let content = content
    v.shader = shader; v.program = program; v.look = "\(scheme)\(content)"
    v.snapshot = { size in MainActor.assumeIsolatedOK {
      let r = ImageRenderer(content: content.environment(\.self, env).frame(width: size.width, height: size.height)); r.scale = env.displayScale; return r.cgImage } }
  }
}
struct OKShaderPicture<Content: View>: View {
  let layer: OKShaderLayer<Content>, view: OKShaderLayerView, redraws: Int
  @Environment(\.self) private var env
  var body: some View { GeometryReader { g in
    if let i = picture(g.size) { Image(decorative: i, scale: env.displayScale).resizable() } } }
  func picture(_ size: CGSize) -> CGImage? {
    view.overrideUserInterfaceStyle = layer.scheme == .dark ? .dark : .light
    layer.set(view, env); return view.picture(size, env.displayScale) }
}

struct OKColorEffect<Content: View>: View {
  let content: Content, shader: Shader, on: Bool
  @State private var broken = false
  @State private var onScreen = false
  @State private var ready = false
  @State private var redraws = 0
  @StateObject private var spare = OKSpare()
  final class OKSpare: ObservableObject { lazy var view = OKShaderLayerView() }
  @Environment(\.colorScheme) private var scheme
  // Widgets are drawn from an archive and can't have such a layer, nor can views UIKit draws be read this way.
  static var possible: Bool { OKProgram.device != nil && Bundle.main.bundleURL.pathExtension != "appex" && !"\(Content.self)".contains("Representable") }
  var body: some View {
    let program = on && !broken && Self.possible ? OKProgram.of(shader) : nil, draws = program != nil && !program!.failed
    content.opacity(draws ? 0.001 : 1)   // not 0: it would stop taking touches
      .overlay { if draws, let program {
        let layer = OKShaderLayer(content: content, shader: shader, program: program, scheme: scheme, shown: { onScreen = true })
        ZStack {
          layer.opacity(onScreen ? 1 : 0)
          if !onScreen, ready || program.ready != nil { OKShaderPicture(layer: layer, view: spare.view, redraws: redraws).onAppear { spare.view.shown = { redraws += 1 } } }
        }.allowsHitTesting(false).accessibilityHidden(true)
          .onAppear { program.whenDone { if program.failed { broken = true } else { ready = true } } } } }
  }
}
extension View {
  public func colorEffect(_ shader: Shader, isEnabled: Bool = true) -> some View { OKColorEffect(content: self, shader: shader, on: isEnabled) }
  public func layerEffect(_ s: Shader, maxSampleOffset: CGSize, isEnabled: Bool = true) -> some View { self }
  public func distortionEffect(_ s: Shader, maxSampleOffset: CGSize, isEnabled: Bool = true) -> some View { self }
}
