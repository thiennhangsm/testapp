import CoreImage
import SwiftUI
import UIKit

/// Registration gate UI (serial-based), styled like Hidden iCloud Tool reference.
struct RegistrationCheckSheet: View {
    @Environment(\.dismiss) private var dismiss

    let deviceId: String
    let identityMissing: Bool
    let isChecking: Bool
    let isRegistered: Bool
    @Binding var showQR: Bool
    let hotDiagLine: String
    let worDiagLine: String
    let onCopy: () -> Void
    let onPaste: () -> Void
    let onCheckAgain: () -> Void
    /// When false (launch gate), hide Close — user stays here until registered.
    let allowsDismiss: Bool

    private var idLabel: String {
        VToolServeConfig.registrationUsesHardwareSerial ? "Serial" : "UDID"
    }

    private var displayId: String {
        let trimmed = deviceId.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty, trimmed != "—" { return trimmed }
        return "—"
    }

    private var statusText: String {
        if isChecking {
            if displayId == "—" {
                return "Detecting device serial…"
            }
            return "Checking registration…"
        }
        if identityMissing || displayId == "—" {
            return "Serial not detected. Paste Serial from Settings → General → About."
        }
        if isRegistered {
            return "Registered on V-Tool server. Opening app…"
        }
        return "Not registered. Tap Copy \(idLabel) to register."
    }

    private var statusColor: Color {
        if isChecking { return Color(red: 0.45, green: 0.48, blue: 0.55) }
        if isRegistered { return Color(red: 0.08, green: 0.68, blue: 0.45) }
        return Color(red: 0.92, green: 0.28, blue: 0.32)
    }

    var body: some View {
        NavigationView {
            ScrollView {
                VStack(spacing: 22) {
                    Image(BuildInfo.brandLogoAsset)
                        .resizable()
                        .scaledToFit()
                        .frame(width: 72, height: 72)
                        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                        .shadow(color: Color.black.opacity(0.08), radius: 8, y: 4)
                        .padding(.top, 8)

                    Text(BuildInfo.displayName)
                        .font(.system(size: 22, weight: .bold))
                        .foregroundStyle(Color(red: 0.12, green: 0.13, blue: 0.18))

                    Text("\(idLabel) for this device")
                        .font(.system(size: 14))
                        .foregroundStyle(Color(red: 0.52, green: 0.54, blue: 0.60))

                    Text(displayId)
                        .font(.system(size: 14, weight: .semibold, design: .monospaced))
                        .foregroundStyle(Color(red: 0.15, green: 0.16, blue: 0.22))
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                        .padding(.horizontal, 14)
                        .background(
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .fill(Color(red: 0.93, green: 0.94, blue: 0.96))
                        )

                    if showQR, displayId != "—" {
                        VStack(spacing: 10) {
                            if let qr = Self.qrImage(for: displayId) {
                                Image(uiImage: qr)
                                    .interpolation(.none)
                                    .resizable()
                                    .scaledToFit()
                                    .frame(width: 180, height: 180)
                                    .padding(16)
                                    .background(
                                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                                            .fill(Color.white)
                                    )
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                                            .stroke(Color.black.opacity(0.08), lineWidth: 1)
                                    )
                            }
                            Text("Scan to copy \(idLabel)")
                                .font(.system(size: 12))
                                .foregroundStyle(Color(red: 0.52, green: 0.54, blue: 0.60))
                        }
                    }

                    HStack(spacing: 10) {
                        Button(action: onCopy) {
                            HStack(spacing: 8) {
                                Image(systemName: "doc.on.doc")
                                Text("Copy \(idLabel)")
                            }
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(.white)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 14)
                            .background(
                                RoundedRectangle(cornerRadius: 14, style: .continuous)
                                    .fill(Color(red: 0.18, green: 0.48, blue: 0.96))
                            )
                        }
                        .buttonStyle(.plain)
                        .disabled(displayId == "—")

                        Button {
                            showQR.toggle()
                        } label: {
                            VStack(spacing: 4) {
                                Image(systemName: showQR ? "qrcode" : "qrcode")
                                    .font(.system(size: 18))
                                Text(showQR ? "Hide QR" : "QR Code")
                                    .font(.system(size: 11, weight: .semibold))
                            }
                            .foregroundStyle(Color(red: 0.18, green: 0.48, blue: 0.96))
                            .frame(width: 88)
                            .padding(.vertical, 10)
                            .background(
                                RoundedRectangle(cornerRadius: 14, style: .continuous)
                                    .stroke(Color(red: 0.18, green: 0.48, blue: 0.96).opacity(0.35), lineWidth: 1.2)
                                    .background(RoundedRectangle(cornerRadius: 14).fill(Color.white))
                            )
                        }
                        .buttonStyle(.plain)
                        .disabled(displayId == "—")
                    }

                    Button(action: onCheckAgain) {
                        Text("Check Again")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(Color(red: 0.18, green: 0.48, blue: 0.96))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 14)
                            .background(
                                RoundedRectangle(cornerRadius: 14, style: .continuous)
                                    .stroke(Color(red: 0.18, green: 0.48, blue: 0.96).opacity(0.35), lineWidth: 1.2)
                                    .background(RoundedRectangle(cornerRadius: 14).fill(Color.white))
                            )
                    }
                    .buttonStyle(.plain)
                    .disabled(isChecking)

                    if identityMissing || displayId == "—" {
                        Button(action: onPaste) {
                            Text("Paste \(idLabel)")
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(Color(red: 0.42, green: 0.25, blue: 0.85))
                        }
                        .buttonStyle(.plain)
                    }

                    Text(statusText)
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(statusColor)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 8)

                    VStack(alignment: .leading, spacing: 4) {
                        Text(hotDiagLine)
                        Text(worDiagLine)
                    }
                    .font(.system(size: 12, design: .monospaced))
                    .foregroundStyle(Color(red: 0.52, green: 0.54, blue: 0.60))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.top, 4)
                }
                .padding(.horizontal, 22)
                .padding(.bottom, 28)
            }
            .background(Color(red: 0.98, green: 0.98, blue: 0.99).ignoresSafeArea())
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                        .opacity(allowsDismiss ? 1 : 0)
                        .disabled(!allowsDismiss)
                        .accessibilityHidden(!allowsDismiss)
                }
            }
        }
    }

    private static func qrImage(for string: String) -> UIImage? {
        let data = Data(string.utf8)
        guard let filter = CIFilter(name: "CIQRCodeGenerator") else { return nil }
        filter.setValue(data, forKey: "inputMessage")
        filter.setValue("M", forKey: "inputCorrectionLevel")
        guard let output = filter.outputImage else { return nil }
        let scaled = output.transformed(by: CGAffineTransform(scaleX: 8, y: 8))
        let context = CIContext()
        guard let cg = context.createCGImage(scaled, from: scaled.extent) else { return nil }
        return UIImage(cgImage: cg)
    }
}