import Foundation
import Metal

public enum RoomShaderError: Error, LocalizedError, Sendable {
    case shaderResourceMissing(String)
    case functionMissing(String)
    case compilationFailed(String, String)

    public var errorDescription: String? {
        switch self {
        case .shaderResourceMissing(let name): return "Missing Metal shader resource: \(name)"
        case .functionMissing(let name): return "Missing Metal function: \(name)"
        case .compilationFailed(let name, let detail): return "Metal shader '\(name)' compilation failed: \(detail)"
        }
    }
}

/// Loads precompiled default Metal library when present, or falls back to runtime MSL compilation
/// from the bundled `Shaders/*.metal` files so builds work even without offline MetalToolchain.
public enum RoomShaderLibrary {
    public static let shaderFileNames: [String] = [
        "RoomShadow.metal",
        "RoomSurfaces.metal",
        "RoomDrum.metal",
        "RoomGlass.metal",
        "RoomLights.metal",
    ]

    /// Shared MSL struct definitions matching `WeShirtRoomShaderTypes/include/RoomCommon.h` (48-byte RoomVertex).
    public static let commonHeaderMSL: String = """
    #include <metal_stdlib>
    using namespace metal;

    typedef struct {
        packed_float3 position; // offset 0,  12 bytes
        packed_float3 normal;   // offset 12, 12 bytes
        packed_float4 color;    // offset 24, 16 bytes
        packed_float2 uv;       // offset 40,  8 bytes
    } RoomVertex;

    typedef struct {
        float4x4 viewProjection;
        float4x4 lightViewProjection;
        float3 cameraPosition;
        float exposure;
        float3 lightDirection;
        float shadowBias;
        float3 lightColor;
        float ambientStrength;
    } RoomFrameUniforms;

    typedef struct {
        float4x4 modelMatrix;
        float4x4 normalMatrix;
        float roughness;
        float metallic;
        float padding0;
        float padding1;
    } RoomDrawUniforms;

    static_assert(sizeof(RoomVertex) == 48, "RoomVertex must be 48 bytes in MSL");
    static_assert(__builtin_offsetof(RoomVertex, normal) == 12, "normal offset must be 12 in MSL");
    static_assert(__builtin_offsetof(RoomVertex, color) == 24, "color offset must be 24 in MSL");
    static_assert(__builtin_offsetof(RoomVertex, uv) == 40, "uv offset must be 40 in MSL");
    static_assert(sizeof(RoomFrameUniforms) == 224, "RoomFrameUniforms must be 224 bytes in MSL");
    static_assert(sizeof(RoomDrawUniforms) == 144, "RoomDrawUniforms must be 144 bytes in MSL");
    """

    public static func loadShaderText(named fileName: String) throws -> String {
        let base = (fileName as NSString).deletingPathExtension
        let ext = (fileName as NSString).pathExtension
        if let url = Bundle.module.url(forResource: base, withExtension: ext, subdirectory: "Shaders") {
            return try String(contentsOf: url, encoding: .utf8)
        }
        if let url = Bundle.module.url(forResource: base, withExtension: ext) {
            return try String(contentsOf: url, encoding: .utf8)
        }
        throw RoomShaderError.shaderResourceMissing(fileName)
    }

    private static func stripHeaderDirectives(_ source: String) -> String {
        source
            .components(separatedBy: .newlines)
            .filter { line in
                let trimmed = line.trimmingCharacters(in: .whitespaces)
                return !trimmed.hasPrefix("#include <metal_stdlib>")
                    && !trimmed.hasPrefix("#include \"RoomCommon.h\"")
                    && !trimmed.hasPrefix("#include \"RoomPBRHelpers.h\"")
                    && trimmed != "using namespace metal;"
            }
            .joined(separator: "\n")
    }

    private static func pbrHelpersBody() throws -> String {
        let raw = try loadShaderText(named: "RoomPBRHelpers.h")
        let stripped = raw
            .components(separatedBy: .newlines)
            .filter { line in
                let trimmed = line.trimmingCharacters(in: .whitespaces)
                return !trimmed.hasPrefix("#ifndef WESHIRT_ROOM_PBR_HELPERS_H")
                    && !trimmed.hasPrefix("#define WESHIRT_ROOM_PBR_HELPERS_H")
                    && !trimmed.hasPrefix("#endif")
                    && !trimmed.hasPrefix("#include <metal_stdlib>")
                    && !trimmed.hasPrefix("#include \"RoomCommon.h\"")
                    && trimmed != "using namespace metal;"
            }
            .joined(separator: "\n")
        return stripped
    }

    /// Compiles a single bundled `.metal` file on `device` (used by unit tests to validate every file independently).
    public static func compileIndividualShader(named fileName: String, device: MTLDevice) throws -> MTLLibrary {
        let body = try loadShaderText(named: fileName)
        let helpers = try pbrHelpersBody()
        let combined = """
        \(commonHeaderMSL)
        \(helpers)
        // ---- \(fileName) ----
        \(stripHeaderDirectives(body))
        """
        do {
            return try device.makeLibrary(source: combined, options: nil)
        } catch {
            throw RoomShaderError.compilationFailed(fileName, error.localizedDescription)
        }
    }

    /// Loads precompiled `default.metallib` from `Bundle.module` if available; otherwise compiles all 5 bundled MSL files.
    public static func loadLibrary(device: MTLDevice) throws -> MTLLibrary {
        if let precompiled = try? device.makeDefaultLibrary(bundle: .module),
           precompiled.makeFunction(name: "room_shadow_vertex") != nil,
           precompiled.makeFunction(name: "room_main_vertex") != nil,
           precompiled.makeFunction(name: "room_surfaces_fragment") != nil,
           precompiled.makeFunction(name: "room_drum_fragment") != nil,
           precompiled.makeFunction(name: "room_glass_fragment") != nil,
           precompiled.makeFunction(name: "room_lights_fragment") != nil {
            return precompiled
        }

        let helpers = try pbrHelpersBody()
        var sections: [String] = [commonHeaderMSL, helpers]
        for fileName in shaderFileNames {
            let src = try loadShaderText(named: fileName)
            sections.append("// ---- \(fileName) ----\n" + stripHeaderDirectives(src))
        }
        let fullSource = sections.joined(separator: "\n\n")
        do {
            return try device.makeLibrary(source: fullSource, options: nil)
        } catch {
            throw RoomShaderError.compilationFailed("combined", error.localizedDescription)
        }
    }
}
