//
//  MPVAPI.swift
//  eavesparrow
//
//  libmpv 运行时加载（dlopen）：libmpv 现在是可选插件，安装在
//  ~/Library/Application Support/EavesSparrow/Plugins/libmpv/，主程序不再链接 -lmpv。
//  只把用到的 18 个函数做成函数指针，类型来自 Vendor/CLibMPV（仅类型，不链接）。
//

import Foundation
import CLibMPV
import Darwin

enum MPVAPI {
    static var isAvailable: Bool { MPVLoader.shared.load() }

    @discardableResult
    static func mpv_client_api_version() -> UInt { MPVLoader.shared.clientApiVersion?() ?? 0 }

    @discardableResult
    static func mpv_error_string(_ error: Int32) -> UnsafePointer<CChar> {
        if let p = MPVLoader.shared.errorString?(error) { return UnsafePointer(p) }
        return UnsafePointer(MPVLoader.fallbackError)
    }

    @discardableResult
    static func mpv_create() -> OpaquePointer? { MPVLoader.shared.create?() }

    @discardableResult
    static func mpv_initialize(_ ctx: OpaquePointer?) -> Int32 { MPVLoader.shared.initialize?(ctx) ?? -1 }

    @discardableResult
    static func mpv_terminate_destroy(_ ctx: OpaquePointer?) { MPVLoader.shared.terminateDestroy?(ctx) }

    @discardableResult
    static func mpv_free_node_contents(_ node: UnsafeMutablePointer<mpv_node>?) {
        MPVLoader.shared.freeNodeContents?(node)
    }

    @discardableResult
    static func mpv_set_option(_ ctx: OpaquePointer?, _ name: String, _ format: mpv_format,
                               _ data: UnsafeMutableRawPointer?) -> Int32 {
        guard let fn = MPVLoader.shared.setOption else { return -1 }
        return name.withCString { n in fn(ctx, n, format.rawValue, data) }
    }

    @discardableResult
    static func mpv_set_option_string(_ ctx: OpaquePointer?, _ name: String, _ value: String) -> Int32 {
        guard let fn = MPVLoader.shared.setOptionString else { return -1 }
        return name.withCString { n in value.withCString { v in fn(ctx, n, v) } }
    }

    @discardableResult
    static func mpv_set_property_string(_ ctx: OpaquePointer?, _ name: String, _ value: String) -> Int32 {
        guard let fn = MPVLoader.shared.setPropertyString else { return -1 }
        return name.withCString { n in value.withCString { v in fn(ctx, n, v) } }
    }

    @discardableResult
    static func mpv_command(_ ctx: OpaquePointer?, _ args: UnsafePointer<UnsafePointer<CChar>?>?) -> Int32 {
        MPVLoader.shared.command?(ctx, args) ?? -1
    }

    @discardableResult
    static func mpv_command_string(_ ctx: OpaquePointer?, _ args: String) -> Int32 {
        guard let fn = MPVLoader.shared.commandString else { return -1 }
        return args.withCString { fn(ctx, $0) }
    }

    @discardableResult
    static func mpv_command_node(_ ctx: OpaquePointer?, _ args: UnsafeMutablePointer<mpv_node>?,
                                 _ result: UnsafeMutablePointer<mpv_node>?) -> Int32 {
        MPVLoader.shared.commandNode?(ctx, args, result) ?? -1
    }

    @discardableResult
    static func mpv_observe_property(_ ctx: OpaquePointer?, _ replyUserdata: UInt64,
                                     _ name: String, _ format: mpv_format) -> Int32 {
        guard let fn = MPVLoader.shared.observeProperty else { return -1 }
        return name.withCString { fn(ctx, replyUserdata, $0, format.rawValue) }
    }

    @discardableResult
    static func mpv_wait_event(_ ctx: OpaquePointer?, _ timeout: Double) -> UnsafeMutablePointer<mpv_event>? {
        MPVLoader.shared.waitEvent?(ctx, timeout)
    }

    @discardableResult
    static func mpv_render_context_create(_ res: UnsafeMutablePointer<OpaquePointer?>?, _ mpv: OpaquePointer?,
                                          _ params: UnsafeMutablePointer<mpv_render_param>?) -> Int32 {
        MPVLoader.shared.renderContextCreate?(res, mpv, params) ?? -1
    }

    @discardableResult
    static func mpv_render_context_free(_ ctx: OpaquePointer?) {
        MPVLoader.shared.renderContextFree?(ctx)
    }

    @discardableResult
    static func mpv_render_context_set_update_callback(_ ctx: OpaquePointer?, _ cb: mpv_render_update_fn?,
                                                       _ cbCtx: UnsafeMutableRawPointer?) {
        MPVLoader.shared.renderContextSetUpdateCallback?(ctx, cb, cbCtx)
    }

    @discardableResult
    static func mpv_render_context_render(_ ctx: OpaquePointer?,
                                          _ params: UnsafeMutablePointer<mpv_render_param>?) -> Int32 {
        MPVLoader.shared.renderContextRender?(ctx, params) ?? -1
    }
}

final class MPVLoader {
    static let shared = MPVLoader()
    static let fallbackError = strdup("libmpv plugin not loaded")!

    private(set) var loaded = false
    private var handle: UnsafeMutableRawPointer?
    private let lock = NSRecursiveLock()

    var clientApiVersion: (@convention(c) () -> UInt)?
    var errorString: (@convention(c) (Int32) -> UnsafePointer<CChar>?)?
    var create: (@convention(c) () -> OpaquePointer?)?
    var initialize: (@convention(c) (OpaquePointer?) -> Int32)?
    var terminateDestroy: (@convention(c) (OpaquePointer?) -> Void)?
    var freeNodeContents: (@convention(c) (UnsafeMutablePointer<mpv_node>?) -> Void)?
    var setOption: (@convention(c) (OpaquePointer?, UnsafePointer<CChar>?, UInt32, UnsafeMutableRawPointer?) -> Int32)?
    var setOptionString: (@convention(c) (OpaquePointer?, UnsafePointer<CChar>?, UnsafePointer<CChar>?) -> Int32)?
    var setPropertyString: (@convention(c) (OpaquePointer?, UnsafePointer<CChar>?, UnsafePointer<CChar>?) -> Int32)?
    var command: (@convention(c) (OpaquePointer?, UnsafePointer<UnsafePointer<CChar>?>?) -> Int32)?
    var commandString: (@convention(c) (OpaquePointer?, UnsafePointer<CChar>?) -> Int32)?
    var commandNode: (@convention(c) (OpaquePointer?, UnsafeMutablePointer<mpv_node>?, UnsafeMutablePointer<mpv_node>?) -> Int32)?
    var observeProperty: (@convention(c) (OpaquePointer?, UInt64, UnsafePointer<CChar>?, UInt32) -> Int32)?
    var waitEvent: (@convention(c) (OpaquePointer?, Double) -> UnsafeMutablePointer<mpv_event>?)?
    var renderContextCreate: (@convention(c) (UnsafeMutablePointer<OpaquePointer?>?, OpaquePointer?, UnsafeMutablePointer<mpv_render_param>?) -> Int32)?
    var renderContextFree: (@convention(c) (OpaquePointer?) -> Void)?
    var renderContextSetUpdateCallback: (@convention(c) (OpaquePointer?, mpv_render_update_fn?, UnsafeMutableRawPointer?) -> Void)?
    var renderContextRender: (@convention(c) (OpaquePointer?, UnsafeMutablePointer<mpv_render_param>?) -> Int32)?

    @discardableResult
    func load() -> Bool {
        lock.lock(); defer { lock.unlock() }
        if loaded { return true }
        let dylib = PluginStore.shared.libmpvDylibURL
        guard FileManager.default.fileExists(atPath: dylib.path) else { return false }
        guard let h = dlopen(dylib.path, RTLD_NOW | RTLD_LOCAL) else {
            let e = dlerror().map { String(cString: $0) } ?? "unknown"
            Log.shared.error("libmpv plugin: dlopen failed: \(e)")
            return false
        }
        func sym<T>(_ name: String, _ type: T.Type) -> T? {
            guard let p = dlsym(h, name) else {
                Log.shared.error("libmpv plugin: missing symbol \(name)")
                return nil
            }
            return unsafeBitCast(p, to: T.self)
        }
        guard
            let fClientApiVersion = sym("mpv_client_api_version", (@convention(c) () -> UInt).self),
            let fErrorString = sym("mpv_error_string", (@convention(c) (Int32) -> UnsafePointer<CChar>?).self),
            let fCreate = sym("mpv_create", (@convention(c) () -> OpaquePointer?).self),
            let fInitialize = sym("mpv_initialize", (@convention(c) (OpaquePointer?) -> Int32).self),
            let fTerminateDestroy = sym("mpv_terminate_destroy", (@convention(c) (OpaquePointer?) -> Void).self),
            let fFreeNode = sym("mpv_free_node_contents", (@convention(c) (UnsafeMutablePointer<mpv_node>?) -> Void).self),
            let fSetOption = sym("mpv_set_option", (@convention(c) (OpaquePointer?, UnsafePointer<CChar>?, UInt32, UnsafeMutableRawPointer?) -> Int32).self),
            let fSetOptionString = sym("mpv_set_option_string", (@convention(c) (OpaquePointer?, UnsafePointer<CChar>?, UnsafePointer<CChar>?) -> Int32).self),
            let fSetPropertyString = sym("mpv_set_property_string", (@convention(c) (OpaquePointer?, UnsafePointer<CChar>?, UnsafePointer<CChar>?) -> Int32).self),
            let fCommand = sym("mpv_command", (@convention(c) (OpaquePointer?, UnsafePointer<UnsafePointer<CChar>?>?) -> Int32).self),
            let fCommandString = sym("mpv_command_string", (@convention(c) (OpaquePointer?, UnsafePointer<CChar>?) -> Int32).self),
            let fCommandNode = sym("mpv_command_node", (@convention(c) (OpaquePointer?, UnsafeMutablePointer<mpv_node>?, UnsafeMutablePointer<mpv_node>?) -> Int32).self),
            let fObserve = sym("mpv_observe_property", (@convention(c) (OpaquePointer?, UInt64, UnsafePointer<CChar>?, UInt32) -> Int32).self),
            let fWaitEvent = sym("mpv_wait_event", (@convention(c) (OpaquePointer?, Double) -> UnsafeMutablePointer<mpv_event>?).self),
            let fRenderCreate = sym("mpv_render_context_create", (@convention(c) (UnsafeMutablePointer<OpaquePointer?>?, OpaquePointer?, UnsafeMutablePointer<mpv_render_param>?) -> Int32).self),
            let fRenderFree = sym("mpv_render_context_free", (@convention(c) (OpaquePointer?) -> Void).self),
            let fRenderCb = sym("mpv_render_context_set_update_callback", (@convention(c) (OpaquePointer?, mpv_render_update_fn?, UnsafeMutableRawPointer?) -> Void).self),
            let fRenderRender = sym("mpv_render_context_render", (@convention(c) (OpaquePointer?, UnsafeMutablePointer<mpv_render_param>?) -> Int32).self)
        else {
            dlclose(h)
            return false
        }

        clientApiVersion = fClientApiVersion
        errorString = fErrorString
        create = fCreate
        initialize = fInitialize
        terminateDestroy = fTerminateDestroy
        freeNodeContents = fFreeNode
        setOption = fSetOption
        setOptionString = fSetOptionString
        setPropertyString = fSetPropertyString
        command = fCommand
        commandString = fCommandString
        commandNode = fCommandNode
        observeProperty = fObserve
        waitEvent = fWaitEvent
        renderContextCreate = fRenderCreate
        renderContextFree = fRenderFree
        renderContextSetUpdateCallback = fRenderCb
        renderContextRender = fRenderRender
        handle = h
        loaded = true
        Log.shared.info("libmpv plugin loaded: \(dylib.path)")
        return true
    }
}
