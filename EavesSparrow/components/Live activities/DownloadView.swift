//
//  DownloadView.swift
//  eavesparrow
//
//  Created by Harsh Vardhan  Goswami  on 17/08/24.
//

import Foundation
import SwiftUI

enum Browser {
    case safari
    case chrome
}

struct DownloadFile {
    var name: String
    var size: Int
    var formattedSize: String
    var browser: Browser
}

class DownloadWatcher: ObservableObject {
    @Published var downloadFiles: [DownloadFile] = []
}
