//
//  PairingQRCodeView.swift
//  neara
//
//  Created by Helloyunho on 11/30/26.
//

import SwiftUI

struct PairingQRCodeView: View {
    let pairingString: String

    var body: some View {
        if let image = PairingQRCode.generate(from: pairingString) {
            Image(decorative: image, scale: 1, orientation: .up).interpolation(.none).resizable()
                .scaledToFit().padding(24).background(.white).clipShape(
                    RoundedRectangle(cornerRadius: 20))
        } else {
            Text("Unable to generate pairing code.").foregroundStyle(.secondary)
        }
    }
}
