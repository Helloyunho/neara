//
//  QRScannerView.swift
//  neara
//
//  Created by Helloyunho on 11/30/26.
//

import SwiftUI

struct QRScannerView: UIViewControllerRepresentable {

    let onScan: (String) -> Void

    func makeUIViewController(context: Context) -> QRScannerViewController {
        let controller = QRScannerViewController()

        controller.onScan = onScan

        return controller
    }

    func updateUIViewController(_ controller: QRScannerViewController, context: Context) {
        controller.onScan = onScan
    }
}
