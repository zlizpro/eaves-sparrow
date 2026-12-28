//
//  FeatureKitHost.swift
//  EavesSparrow
//
//  M0 spike probe for feature plugin dylibs (feature-notes).
//  Gated by env EAVESSPARROW_FEATURE_SPIKE=<dylib path>: dlopen → dlsym → abi_version check → JSON hello.
//  Production FeatureKitHost (M1) replaces this thin probe.
//

import Foundation
import ObjectiveC

enum FeatureKitSpike {
    static func runIfRequested() {
        guard let path = ProcessInfo.processInfo.environment["EAVESSPARROW_FEATURE_SPIKE"], !path.isEmpty else { return }
        run(path: path)
    }

    private static func run(path: String) {
        NSLog("[featurekit] spike start dylib=\(path)")
        guard let handle = dlopen(path, RTLD_NOW | RTLD_LOCAL) else {
            let err = dlerror().map { String(cString: $0) } ?? "unknown"
            NSLog("[featurekit] dlopen FAILED: \(err)")
            return
        }
        NSLog("[featurekit] dlopen ok")

        // Style A: @_cdecl C symbols (dlsym by plain C name)
        if let verSym = dlsym(handle, "es_notes_abi_version"),
           let helloSym = dlsym(handle, "es_notes_hello"),
           let freeSym = dlsym(handle, "es_notes_free") {
            typealias VerFn = @convention(c) () -> Int32
            typealias HelloFn = @convention(c) () -> UnsafeMutablePointer<CChar>?
            typealias FreeFn = @convention(c) (UnsafeMutablePointer<CChar>?) -> Void

            let ver = unsafeBitCast(verSym, to: VerFn.self)()
            if ver == 1 {
                NSLog("[featurekit] c abi_version=\(ver) OK")
            } else {
                NSLog("[featurekit] c abi_version=\(ver) MISMATCH")
            }
            if let ptr = unsafeBitCast(helloSym, to: HelloFn.self)() {
                let json = String(cString: ptr)
                NSLog("[featurekit] hello c=\(json)")
                unsafeBitCast(freeSym, to: FreeFn.self)(ptr)
            }
        } else {
            let err = dlerror().map { String(cString: $0) } ?? "unknown"
            NSLog("[featurekit] c shim dlsym FAILED: \(err)")
        }

        // Style B: ObjC class (objc_getClass + class_getClassMethod)
        if let raw = objc_getClass("ESNotesShim") {
            let cls = raw as! AnyClass
            let selVer = NSSelectorFromString("abiVersion")
            if let m = class_getClassMethod(cls, selVer) {
                typealias Fn = @convention(c) (AnyObject, Selector) -> Int32
                let v = unsafeBitCast(method_getImplementation(m), to: Fn.self)(cls, selVer)
                NSLog("[featurekit] objc abiVersion=\(v)")
            } else {
                NSLog("[featurekit] objc class method abiVersion NOT found")
            }
            let selHello = NSSelectorFromString("hello")
            if let m = class_getClassMethod(cls, selHello) {
                typealias Fn = @convention(c) (AnyObject, Selector) -> Unmanaged<NSString>
                let s = unsafeBitCast(method_getImplementation(m), to: Fn.self)(cls, selHello).takeUnretainedValue() as String
                NSLog("[featurekit] hello objc=\(s)")
            } else {
                NSLog("[featurekit] objc class method hello NOT found")
            }
        } else {
            NSLog("[featurekit] objc class ESNotesShim NOT found")
        }

        // Spike keeps the handle open until process exit (production host owns unload lifecycle).
        dlclose(handle)
    }
}
