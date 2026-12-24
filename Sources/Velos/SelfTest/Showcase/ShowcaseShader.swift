#if DEBUG
import AppKit
import Metal

/// README 配图的底图（见 DebugShowcase）：用显卡逐像素画出来，不用任何现成的图片
enum ShowcaseShader {
    /// - Parameter mask: 灰度图，交给代码里的 texture(1)（标题的字形）
    static func image(_ source: String, size: CGSize, uniforms: [Float], mask: CGImage? = nil) -> CGImage? {
        let w = Int(size.width), h = Int(size.height)
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm, width: w, height: h, mipmapped: false)
        descriptor.usage = [.shaderWrite]
        descriptor.storageMode = .shared
        guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue(),
              let function = try? device.makeLibrary(source: source, options: nil).makeFunction(name: "draw"),
              let pipeline = try? device.makeComputePipelineState(function: function),
              let texture = device.makeTexture(descriptor: descriptor),
              let shape = maskTexture(mask, device: device),
              let buffer = queue.makeCommandBuffer(), let encoder = buffer.makeComputeCommandEncoder() else { return nil }
        encoder.setComputePipelineState(pipeline)
        encoder.setBytes(uniforms, length: uniforms.count * 4, index: 0)
        encoder.setTexture(texture, index: 0)
        encoder.setTexture(shape, index: 1)
        encoder.dispatchThreads(MTLSize(width: w, height: h, depth: 1), threadsPerThreadgroup: MTLSize(width: 16, height: 16, depth: 1))
        encoder.endEncoding()
        buffer.commit()
        buffer.waitUntilCompleted()
        var bytes = [UInt8](repeating: 0, count: w * h * 4)
        texture.getBytes(&bytes, bytesPerRow: w * 4, from: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0)
        guard let provider = CGDataProvider(data: Data(bytes) as CFData), let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        return CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: w * 4, space: space,
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue), provider: provider,
                       decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }

    private static func maskTexture(_ mask: CGImage?, device: MTLDevice) -> MTLTexture? {
        let w = mask?.width ?? 1, h = mask?.height ?? 1
        var bytes = [UInt8](repeating: 0, count: w * h)
        if let mask {
            CGContext(data: &bytes, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w, space: CGColorSpaceCreateDeviceGray(),
                      bitmapInfo: CGImageAlphaInfo.none.rawValue)?.draw(mask, in: CGRect(x: 0, y: 0, width: w, height: h))
        }
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .r8Unorm, width: w, height: h, mipmapped: false)
        let texture = device.makeTexture(descriptor: descriptor)
        texture?.replace(region: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0, withBytes: bytes, bytesPerRow: w)
        return texture
    }
}

/// 同一片山和湖，在一天里的不同时候
enum ShowcaseLandscape {
    /// 颜色都写成 0xRRGGBB
    struct Light {
        var top: UInt32, mid: UInt32, low: UInt32        // 天空：顶上、中间、地平线
        var sun: UInt32, disc: UInt32, sunAt: CGPoint, sunSize: Float, glow: Float
        var far: UInt32, near: UInt32                    // 远山、近山
        var haze: UInt32, mist: Float                    // 山脚的雾
        var cloud: Float, stars: Float, exposure: Float
        /// 日落特写用：水面多高、从第几层山开始画、拉近多少、往哪边挪、山多高
        var horizon: Float = 0.765, first: Float = 0, zoom: Float = 1, shift: Float = 0, lift: Float = 1
    }

    static let source = """
    #include <metal_stdlib>
    using namespace metal;
    struct U {
        float4 top, mid, low, sun, disc, far, near, haze;
        float2 size, origin, stage, sunAt;
        float sunSize, glow, mist, cloud, stars, exposure, horizon, first; float zoom, shift, lift, grain;
        float4 inkTop, inkBottom, box;   // 标题的颜色和位置（舞台里的比例）；box.w 是 0 就没有标题
    };
    static float hash(float2 p) { p = fract(p * float2(123.34, 456.21)); p += dot(p, p + 45.32); return fract(p.x * p.y); }
    static float noise(float2 p) {
        float2 i = floor(p), f = fract(p); f = f*f*f*(f*(f*6-15)+10);
        return mix(mix(hash(i), hash(i+float2(1,0)), f.x), mix(hash(i+float2(0,1)), hash(i+float2(1,1)), f.x), f.y);
    }
    static float fbm(float2 p, int n) { float a = 0.5, s = 0, t = 0; for (int i = 0; i < n; i++) { s += a*noise(p); t += a; p = p*2.03 + float2(17.1, 9.2); a *= 0.5; } return s/t; }
    static float ridged(float x, float seed, int n, float gain) {
        float a = 0.5, s = 0, t = 0, w = 1; float2 p = float2(x, seed);
        for (int i = 0; i < n; i++) { float v = 1 - abs(2*noise(p) - 1); v *= v; s += a*v*w; t += a; w = clamp(v*1.4, 0.0, 1.0); p = p*2.07 + float2(3.7, 11.3); a *= gain; }
        return s/t;
    }
    // 山脊的高度（从上往下，0 是舞台顶）
    static float ridge(int i, float x) {
        switch (i) {
        case 0: return 0.520 - 0.200*ridged(x*1.10 + 3.1, 1.7, 6, 0.50);
        case 1: return 0.585 - 0.215*ridged(x*1.45 + 7.9, 5.3, 6, 0.50);
        case 2: return 0.640 - 0.190*ridged(x*1.75 + 1.4, 9.1, 6, 0.50);
        case 3: return 0.690 - 0.165*ridged(x*1.60 + 12.6, 13.7, 6, 0.48);
        case 4: return 0.722 - 0.115*ridged(x*2.10 + 4.2, 17.9, 6, 0.47);
        default: return 0.742 - 0.060*ridged(x*2.70 + 9.7, 23.3, 6, 0.47);
        }
    }
    static float pines(float x) {
        float h = 0;
        for (int j = 0; j < 2; j++) {
            float w = j == 0 ? 0.0046 : 0.0068, c = floor(x/w);
            for (int o = -1; o <= 1; o++) {
                float id = c + float(o), s = hash(float2(id, 3.0 + j*9.0));
                float grove = smoothstep(0.44, 0.66, noise(float2(id*w*6.5, 2.0 + j)));
                float tall = (0.007 + 0.017*s*s) * grove * (j == 0 ? 0.8 : 1.15);
                float dx = abs(x - (id + 0.2 + 0.6*hash(float2(id, 8.0 + j)))*w) / (w*0.62);
                float saw = 0.10*abs(fract(dx*3.0) - 0.5);
                h = max(h, tall * clamp(1.0 - dx - saw, 0.0, 1.0));
            }
        }
        return h;
    }
    static float3 sky(float2 p, constant U &u) {
        float t = clamp(p.y / u.horizon, 0.0, 1.0);
        float3 c = t < 0.55 ? mix(u.top.rgb, u.mid.rgb, smoothstep(0.0, 0.55, t)) : mix(u.mid.rgb, u.low.rgb, smoothstep(0.55, 1.0, t));
        float asp = u.stage.x / u.stage.y;
        float2 q = float2((p.x - u.sunAt.x)*asp, p.y - u.sunAt.y);
        float d = length(q);
        c += u.sun.rgb * u.glow * (0.55*exp(-d*9.0) + 0.38*exp(-d*3.2) + 0.16*exp(-d*1.4));
        c += u.sun.rgb * u.glow * 0.20 * exp(-abs(q.y)*7.0) * exp(-abs(q.x)*1.1);
        // 薄云：横着拉长的
        float2 cp = float2(p.x*2.2, p.y*11.0);
        float w = fbm(cp + 1.7*fbm(cp*0.6 + 4.0, 4), 6);
        float cl = smoothstep(0.50, 0.80, w) * smoothstep(0.02, 0.22, p.y) * (1 - smoothstep(0.42, 0.60, p.y));
        float lit = exp(-d*1.9);
        c = mix(c, mix(u.haze.rgb*1.02, u.sun.rgb*1.05 + 0.05, lit), cl * u.cloud);
        // 星星
        if (u.stars > 0) {
            float2 g = p * float2(asp, 1) * 64.0; float2 id = floor(g); float h = hash(id + 7.0);
            if (h > 0.86) {
                float2 o = float2(hash(id + 1.3), hash(id + 4.7))*0.7 + 0.15; float r = length(fract(g) - o);
                float m = pow(hash(id + 9.1), 5.0);
                c += u.stars * (0.12 + 0.95*m) * exp(-r*r*(520.0 - 330.0*m)) * (1 - smoothstep(0.18, 0.52, p.y)) * (1 - 0.9*cl);
            }
        }
        // 太阳 / 月亮
        float disc = 1 - smoothstep(u.sunSize*0.955, u.sunSize*1.03, d);
        float3 face = mix(u.disc.rgb*(u.stars > 0 ? 1.12 : 1.30), u.sun.rgb*1.12, (0.10 + 0.55*smoothstep(0.05, 0.10, u.sunSize))*smoothstep(-0.25, 1.05, q.y/u.sunSize));
        c = mix(c, face, disc * (1 - 0.30*cl*u.cloud));
        return c;
    }
    static float3 land(float2 p, constant U &u, texture2d<float> title) {
        float3 c = sky(p, u);
        float asp = u.stage.x / u.stage.y;
        for (int i = int(u.first); i < 6; i++) {
            if (i == 4 && u.box.w > 0) {
                constexpr sampler pick(filter::linear, address::clamp_to_edge);
                float2 b = (p - u.box.xy) / u.box.zw;
                float3 ink = mix(u.inkTop.rgb, u.inkBottom.rgb, smoothstep(0.0, 1.0, clamp(b.y*0.72 + b.x*0.28, 0.0, 1.0)));
                float3 hz = u.haze.rgb + u.sun.rgb * u.glow * 0.20 * exp(-abs(p.x - u.sunAt.x)*asp*1.6);
                ink = mix(ink, hz, 0.62*u.mist*smoothstep(0.45, 1.15, b.y));   // 底下化进雾里
                c = mix(c, ink, title.sample(pick, p).r);
            }
            float x = p.x * asp * u.zoom + u.shift;
            float r = u.horizon - (0.765 - ridge(i, x)) * u.lift, d = p.y - r;
            float edge = smoothstep(-0.0007, 0.0007, i == 5 ? d + pines(x) : d);
            d = max(d, 0.0);
            if (edge <= 0) continue;
            float k = float(i) / 5.0;
            float3 body = mix(u.far.rgb, u.near.rgb, pow(k, 1.15));
            // 山坡的明暗：顺着坡往下的沟
            float2 q = float2(x*(13.0 - 3.0*k) + 0.55*fbm(float2(x*6.0, p.y*9.0) + i*3.1, 3), d*5.0 + i*7.7);
            float e = 0.11 * tanh((u.sunAt.x - p.x)*5.0);
            float slope = fbm(q, 6) - fbm(q + float2(e, -0.05), 6);
            body *= 1.0 + clamp(slope*3.0, -0.26, 0.30) * (0.35 + 0.40*k) * smoothstep(0.0, 0.03, d) * exp(-d*4.5);
            // 迎着太阳的山脊亮一点
            float2 s = float2((p.x - u.sunAt.x)*asp, p.y - u.sunAt.y);
            body += u.sun.rgb * u.glow * 0.42 * exp(-length(s)*2.6) * exp(-d*26.0) * (1 - 0.6*k);
            // 山脚化进雾里
            float drop = u.horizon - r;
            float fog = smoothstep(0.02, 0.95, d / max(drop, 0.03)) * u.mist * (1.0 - 0.52*k);
            fog += 0.22*u.mist * smoothstep(0.45, 0.8, fbm(float2(x*1.6 + i*5.0, p.y*9.0), 5)) * smoothstep(0.0, 0.09, d);
            float3 hz = u.haze.rgb + u.sun.rgb * u.glow * 0.20 * exp(-abs(p.x - u.sunAt.x)*asp*1.6);
            body = mix(body, hz, clamp(fog, 0.0, 1.0));
            c = mix(c, body, edge);
        }
        return c;
    }
    kernel void draw(constant U &u [[buffer(0)]], texture2d<float, access::write> out [[texture(0)]],
                     texture2d<float> title [[texture(1)]], uint2 id [[thread_position_in_grid]]) {
        float3 sum = 0;
        const int AA = 3;
        for (int a = 0; a < AA*AA; a++) {
            float2 px = float2(id) + (float2(a % AA, a / AA) + 0.5) / float(AA);
            float2 p = (px - u.origin) / u.stage;
            float asp = u.stage.x / u.stage.y;
            float3 c;
            if (p.y < u.horizon) c = land(p, u, title);
            else {
                // 湖：倒影，越近波纹越大
                float d = p.y - u.horizon, z = 0.035 / (d + 0.016);
                float2 w = float2(p.x*asp*7.0*z + 3.0, z*26.0);
                float n1 = fbm(w, 4) - 0.5, n2 = fbm(w*2.7 + 9.0, 4) - 0.5;
                float amp = d*(0.06 + 0.62*d);
                float2 m = float2(p.x + (n1*0.7 + n2*0.3)*amp*0.30, u.horizon - d*0.98 - (n1 + 0.35*n2)*amp*0.85 - 0.002);
                c = land(float2(m.x, clamp(m.y, 0.02, u.horizon - 0.002)), u, title);
                float3 deep = mix(u.near.rgb, u.haze.rgb, 0.35);
                float fres = mix(0.08, 0.36, smoothstep(0.0, 0.30, d));
                c = mix(c, deep, fres);
                c *= 1.0 + n1*0.10*smoothstep(0.0, 0.05, d);
                // 太阳在水面的一道光
                float wd = 0.020 + d*0.42;
                float gl = exp(-pow((p.x - u.sunAt.x)*asp/wd, 2.0));
                float sp = smoothstep(0.02, 0.34, n1*0.8 + n2 + 0.10);
                c += u.sun.rgb * u.glow * gl * (0.10 + 0.95*sp) * exp(-d*2.4) * 0.62;
                // 水边一线雾
                c = mix(c, u.haze.rgb, 0.55*u.mist*exp(-d*55.0));
            }
            sum += max(c, 0.0);
        }
        float3 c = sum / float(AA*AA) * u.exposure;
        c = c / (1.0 + max(c - 0.82, 0.0)*0.85);                       // 高光柔一点
        c = select(1.055*pow(c, 1.0/2.4) - 0.055, c*12.92, c <= 0.0031308);
        float g = hash(float2(id) + 0.37) + hash(float2(id) + 11.7) - 1.0;   // 细颗粒：和图标一样，也免得渐变出条纹
        c += g * 0.0125 * u.grain;
        out.write(float4(clamp(c, 0.0, 1.0), 1), id);
    }
    """

    /// 立在山后面的标题
    struct Title {
        let shape: CGImage       // 和舞台一样大的灰度图，字是白的
        let box: CGRect          // 字在舞台里的位置（比例）
        let top: UInt32, bottom: UInt32
    }

    /// - Parameters:
    ///   - stage: 构图对着这一块（像素，左上角为原点），外面接着画出去
    ///   - grain: 细颗粒多重；压得很小的图不要颗粒
    static func image(_ light: Light, size: CGSize, stage: CGRect, title: Title? = nil, grain: Float = 1) -> CGImage? {
        func linear(_ v: UInt32) -> [Float] {
            [v >> 16, v >> 8, v].map { let x = Float($0 & 0xFF) / 255; return x <= 0.04045 ? x / 12.92 : pow((x + 0.055) / 1.055, 2.4) } + [1]
        }
        let colors = [light.top, light.mid, light.low, light.sun, light.disc, light.far, light.near, light.haze].flatMap(linear)
        let place = [size.width, size.height, stage.minX, stage.minY, stage.width, stage.height, light.sunAt.x, light.sunAt.y].map { Float($0) }
        let box = title?.box ?? .zero
        return ShowcaseShader.image(source, size: size, uniforms: colors + place
            + [light.sunSize, light.glow, light.mist, light.cloud, light.stars, light.exposure, light.horizon, light.first]
            + [light.zoom, light.shift, light.lift, grain]
            + linear(title?.top ?? 0) + linear(title?.bottom ?? 0) + [box.minX, box.minY, box.width, box.height].map { Float($0) }, mask: title?.shape)
    }

    // 早、上午、下午、傍晚、夜里
    static let dawn = Light(top: 0xD3BCF2, mid: 0xFFC3D0, low: 0xFFCBB0, sun: 0xFFA878, disc: 0xFFA05C, sunAt: CGPoint(x: 0.072, y: 0.392), sunSize: 0.042, glow: 0.62,
                            far: 0xF29DAE, near: 0x643A66, haze: 0xFFC9BC, mist: 0.88, cloud: 0.62, stars: 0, exposure: 1.02)
    static let morning = Light(top: 0xC3D3CF, mid: 0xE0E6D6, low: 0xFAF1DC, sun: 0xFFF0CC, disc: 0xFFFDF4, sunAt: CGPoint(x: 0.30, y: 0.20), sunSize: 0.027, glow: 0.42,
                               far: 0xB9CBBE, near: 0x46655A, haze: 0xF3F1DE, mist: 0.86, cloud: 0.80, stars: 0, exposure: 1.0)
    static let afternoon = Light(top: 0xF0905E, mid: 0xFFAC7C, low: 0xFFC49C, sun: 0xFFA05E, disc: 0xFF8A40, sunAt: CGPoint(x: 0.930, y: 0.200), sunSize: 0.034, glow: 0.40,
                                 far: 0xEE9A62, near: 0x6B3426, haze: 0xFFC096, mist: 0.84, cloud: 0.62, stars: 0, exposure: 1.02)
    static let sunset = Light(top: 0x5D4470, mid: 0xC2666F, low: 0xFFA868, sun: 0xFFAE62, disc: 0xFFE9B0, sunAt: CGPoint(x: 0.56, y: 0.440), sunSize: 0.040, glow: 0.62,
                              far: 0xB8656F, near: 0x2E1E3A, haze: 0xE98E72, mist: 0.72, cloud: 0.80, stars: 0, exposure: 1.0)
    static let night = Light(top: 0x151129, mid: 0x2B2446, low: 0x54426E, sun: 0xCFC2F2, disc: 0xFFF4E0, sunAt: CGPoint(x: 0.90, y: 0.18), sunSize: 0.030, glow: 0.15,
                             far: 0x463A64, near: 0x110D20, haze: 0x5E4C7C, mist: 0.62, cloud: 0.26, stars: 1.0, exposure: 1.0)
    /// 傍晚录下来的那场日落：太阳很大，快碰到山了。sink：0 刚碰到山，1 落下去一半，天也暗下来
    static func sundown(_ sink: Double) -> Light {
        func mix(_ a: UInt32, _ b: UInt32) -> UInt32 {
            [16, 8, 0].reduce(0) { sum, bits in
                let from = Double((a >> bits) & 0xFF), to = Double((b >> bits) & 0xFF)
                return sum | UInt32(from + (to - from) * sink) << UInt32(bits)
            }
        }
        return Light(top: mix(0x7A4A74, 0x4A2F63), mid: mix(0xE0706A, 0xB64B60), low: mix(0xFFB070, 0xFF8F55), sun: mix(0xFF9A52, 0xFF8246), disc: 0xFFF0C4,
                     sunAt: CGPoint(x: sundownSun.x, y: sundownSun.y + 0.155*sink), sunSize: Float(sundownSun.radius), glow: 0.66,
                     far: mix(0xB4566A, 0x873C5C), near: mix(0x2B1836, 0x1D112E), haze: mix(0xF08C6A, 0xC7645C), mist: 0.55, cloud: 0.85, stars: 0, exposure: 1.0,
                     horizon: 0.70, first: 2, zoom: 0.62, shift: 1.52, lift: 0.86)
    }
    /// 那个大太阳（占画面高度的比例；x 占宽度的比例）
    static let sundownSun = (x: 0.60, y: 0.405, radius: 0.125)
}

/// 步道地图的底：等高线、山影、湖
enum ShowcaseTrailMap {
    static let source = """
    #include <metal_stdlib>
    using namespace metal;
    static float hash(float2 p) { p = fract(p * float2(123.34, 456.21)); p += dot(p, p + 45.32); return fract(p.x * p.y); }
    static float noise(float2 p) { float2 i = floor(p), f = fract(p); f = f*f*f*(f*(f*6-15)+10);
        return mix(mix(hash(i), hash(i+float2(1,0)), f.x), mix(hash(i+float2(0,1)), hash(i+float2(1,1)), f.x), f.y); }
    static float fbm(float2 p, int n) { float a = 0.5, s = 0, t = 0; for (int i = 0; i < n; i++) { s += a*noise(p); t += a; p = float2x2(0.8, 0.6, -0.6, 0.8)*p*2.03 + 7.1; a *= 0.5; } return s/t; }
    static float hill(float2 p, float2 c, float2 r) { float2 d = (p - c)/r; return exp(-dot(d, d)); }
    static float land(float2 p) {
        float2 q = p + 26.0*(float2(fbm(p/70.0, 4), fbm(p/70.0 + 31.0, 4)) - 0.5);
        float h = 470.0;
        h += 800.0*hill(q, float2(560, 122), float2(118, 92));
        h += 380.0*hill(q, float2(430, 40), float2(120, 80)) + 420.0*hill(q, float2(760, 30), float2(120, 110));
        h += 330.0*hill(q, float2(300, 170), float2(120, 90)) + 300.0*hill(q, float2(800, 250), float2(80, 110));
        h += 260.0*hill(q, float2(150, 60), float2(150, 130)) + 300.0*hill(q, float2(470, 470), float2(170, 70));
        h -= 330.0*hill(q, float2(655, 322), float2(118, 50)) + 150.0*hill(q, float2(420, 330), float2(190, 34));
        h += 150.0*(fbm(p/95.0 + 3.0, 6) - 0.5) + 46.0*(fbm(p/26.0 + 9.0, 4) - 0.5);
        return h;
    }
    static float3 rgb(uint v) { return float3((v >> 16) & 255, (v >> 8) & 255, v & 255)/255.0; }
    kernel void draw(constant float4 &u [[buffer(0)]], texture2d<float, access::write> out [[texture(0)]], uint2 id [[thread_position_in_grid]]) {
        float3 sum = 0;
        for (int a = 0; a < 4; a++) {
            float2 p = (float2(id) + (float2(a & 1, a >> 1) + 0.5)*0.5)/u.x + u.yz;
            float e = 0.7, h = land(p);
            float2 g = float2(land(p + float2(e, 0)) - land(p - float2(e, 0)), land(p + float2(0, e)) - land(p - float2(0, e)))/(2.0*e);
            float3 c = mix(rgb(0xE9EBD6), rgb(0xF3EEDC), smoothstep(400.0, 620.0, h));
            c = mix(c, rgb(0xF7EBD8), smoothstep(600.0, 800.0, h));
            c = mix(c, rgb(0xF4DFC9), smoothstep(780.0, 1000.0, h));
            c = mix(c, rgb(0xEECFBC), smoothstep(980.0, 1180.0, h));
            c = mix(c, rgb(0xF9EEE6), smoothstep(1190.0, 1270.0, h));
            float wood = smoothstep(0.50, 0.60, fbm(p/64.0 + 17.0, 5)) * (1 - smoothstep(800.0, 900.0, h));
            c = mix(c, rgb(0xD5DFC2), wood*0.75);
            float3 n = normalize(float3(-g*0.055, 1.0));
            float s = dot(n, normalize(float3(-0.55, -0.62, 0.75))) - normalize(float3(-0.55, -0.62, 0.75)).z;
            c = mix(c, rgb(0x8A6478), clamp(-s*0.62, 0.0, 0.34));
            c = mix(c, rgb(0xFFFBF2), clamp(s*0.75, 0.0, 0.42));
            float water = 382.0, slope = max(length(g), 0.4);
            if (h > water) {
                float m = abs(fract(h/40.0 + 0.5) - 0.5)*40.0/slope, M = abs(fract(h/200.0 + 0.5) - 0.5)*200.0/slope;
                c = mix(c, rgb(0xA87B5E), 0.34*(1 - smoothstep(0.22, 0.72, m)));
                c = mix(c, rgb(0x9A6A50), 0.42*(1 - smoothstep(0.42, 1.0, M)));
            } else {
                float deep = clamp((water - h)/120.0, 0.0, 1.0);
                c = mix(rgb(0xCFE2DE), rgb(0xA9CBC9), deep);
                float m = abs(fract(h/30.0 + 0.5) - 0.5)*30.0/slope;
                c = mix(c, rgb(0x7FAEAE), 0.25*(1 - smoothstep(0.2, 0.7, m)));
            }
            float shore = abs(h - water)/slope;
            c = mix(c, rgb(0x6FA0A2), 0.75*(1 - smoothstep(0.35, 0.95, shore)));
            sum += c;
        }
        float3 c = sum/4.0 + (hash(float2(id)) - 0.5)*0.012;
        out.write(float4(clamp(c, 0.0, 1.0), 1), id);
    }
    """

    static func image(size: CGSize, scale: CGFloat) -> CGImage? {
        ShowcaseShader.image(source, size: CGSize(width: size.width * scale, height: size.height * scale), uniforms: [Float(scale), 0, 0, 0])
    }
}

/// 山有小口，仿佛若有光
enum ShowcaseCave {
    static let source = """
    #include <metal_stdlib>
    using namespace metal;
    static float hash(float2 p) { p = fract(p * float2(123.34, 456.21)); p += dot(p, p + 45.32); return fract(p.x * p.y); }
    static float noise(float2 p) { float2 i = floor(p), f = fract(p); f = f*f*f*(f*(f*6-15)+10);
        return mix(mix(hash(i), hash(i+float2(1,0)), f.x), mix(hash(i+float2(0,1)), hash(i+float2(1,1)), f.x), f.y); }
    static float fbm(float2 p, int n) { float a = 0.5, s = 0, t = 0; for (int i = 0; i < n; i++) { s += a*noise(p); t += a; p = p*2.03 + float2(17.1, 9.2); a *= 0.5; } return s/t; }
    static float ridged(float x, float seed) { float a = 0.5, s = 0, t = 0, w = 1; float2 p = float2(x, seed);
        for (int i = 0; i < 6; i++) { float v = 1 - abs(2*noise(p) - 1); v *= v; s += a*v*w; t += a; w = clamp(v*1.4, 0.0, 1.0); p = p*2.07 + float2(3.7, 11.3); a *= 0.5; } return s/t; }
    static float3 lin(uint v) { float3 c = float3((v >> 16) & 255, (v >> 8) & 255, v & 255)/255.0; return pow(c, 2.2); }
    // 洞口：上圆下宽的小口，边上毛毛的。负数在里面
    static float mouth(float2 p, float h) {
        float2 q = float2(p.x - 0.60, h - p.y);
        float rough = 0.010*(fbm(float2(p.x*34.0, p.y*34.0), 4) - 0.5)*2.0;
        float2 k = float2(abs(q.x)*(1.0 + 0.10*sign(q.x)), max(q.y - 0.135, 0.0));
        return length(float2(k.x, k.y*0.80)) - 0.078 - 0.030*clamp(1.0 - q.y/0.12, 0.0, 1.0) + rough;
    }
    static float3 beyond(float2 p, float h) {   // 洞里看到的
        float y = h - p.y;
        float3 c = mix(lin(0xFFE2A4), lin(0xFFF7E2), smoothstep(0.02, 0.22, y));
        float r = 0.070 + 0.050*ridged(p.x*9.0, 4.0);
        c = mix(c, lin(0xF2C47E), (1 - smoothstep(r - 0.002, r + 0.002, y))*0.62);
        float r2 = 0.034 + 0.030*ridged(p.x*13.0 + 3.0, 8.0);
        c = mix(c, lin(0xD9A35F), (1 - smoothstep(r2 - 0.002, r2 + 0.002, y))*0.66);
        return c*1.05;
    }
    static float3 scene(float2 p, float h) {
        float3 c = mix(lin(0xE6D3DE), lin(0xF6DDD2), smoothstep(0.0, 0.5, p.y));
        float3 light = lin(0xFFCB85);
        for (int i = 0; i < 3; i++) {
            float x = p.x*(0.9 + 0.35*i) + 2.3*i + 0.6;
            float r = (i == 0 ? 0.10 : i == 1 ? 0.20 : 0.36) - (i == 0 ? 0.13 : i == 1 ? 0.20 : 0.33)*(ridged(x, 3.1 + 5.0*i) - 0.40), d = p.y - r;
            if (i == 2) d += 0.10*exp(-pow((p.x - 0.62)/0.26, 2.0));
            float e = smoothstep(-0.0015, 0.0015, d); if (e <= 0) continue; d = max(d, 0.0);
            float3 body = i == 0 ? lin(0xC9A6B4) : i == 1 ? lin(0x9B7488) : lin(0x4B3350);
            float2 q = float2(p.x*(15.0 - 2.0*i) + 0.8*fbm(p*8.0 + 4.0*i, 4), d*5.5 + i*7.0);
            float s = fbm(q, 7) - fbm(q + float2(0.13*sign(0.60 - p.x + 0.0001)*smoothstep(0.0, 0.08, abs(p.x - 0.60)), -0.07), 7);
            body *= 1.0 + clamp(s*(i == 2 ? 6.5 : 3.0), -0.50, 0.70);
            body = mix(body, lin(0xEFD3CC), smoothstep(0.0, 0.75, d)*(i == 2 ? 0.16 : 0.80));
            c = mix(c, body, e);
        }
        float d = mouth(p, h);
        c += light*(0.50*exp(-max(d, 0.0)*17.0) + 0.17*exp(-max(d, 0.0)*5.0));
        return mix(beyond(p, h), c, smoothstep(-0.0022, 0.0022, d));
    }
    kernel void draw(constant float4 &u [[buffer(0)]], texture2d<float, access::write> out [[texture(0)]], uint2 id [[thread_position_in_grid]]) {
        float3 sum = 0; float asp = u.x/u.y, h = 0.735;
        for (int a = 0; a < 4; a++) {
            float2 p = (float2(id) + (float2(a & 1, a >> 1) + 0.5)*0.5)/u.xy; p.x = (p.x - 0.5)*asp*0.60 + 0.5;
            float3 c;
            if (p.y < h) c = scene(p, h);
            else {
                float d = p.y - h, z = 0.05/(d + 0.02);
                float n = fbm(float2(p.x*9.0*z, z*30.0), 4) - 0.5;
                c = scene(float2(p.x + n*d*0.14, h - d*1.02 - n*d*0.42), h);
                c = mix(c, lin(0x54405C), 0.18);
                float gl = exp(-pow((p.x - 0.60)/(0.060 + d*0.34), 2.0));
                c += lin(0xFFCB85)*gl*(0.06 + 0.85*smoothstep(0.02, 0.25, n))*exp(-d*3.2)*0.62;
                c = mix(c, lin(0xF3D9C8), 0.30*exp(-d*60.0));
            }
            sum += c;
        }
        float3 c = sum/4.0; c = c/(1.0 + max(c - 0.8, 0.0)*0.9); c = pow(max(c, 0.0), 1.0/2.2) + (hash(float2(id)) + hash(float2(id) + 3.3) - 1.0)*0.012;
        out.write(float4(clamp(c, 0.0, 1.0), 1), id);
    }
    """

    static func image(size: CGSize) -> CGImage? { ShowcaseShader.image(source, size: size, uniforms: [Float(size.width), Float(size.height), 0, 0]) }
}
#endif
