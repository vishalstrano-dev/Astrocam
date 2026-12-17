import SwiftUI

struct ContentView: View {
    @StateObject private var cam = CameraManager()

    // Locked-in palette
    private let bgBlack = Color.black
    private let offWhite = Color(red: 0.95, green: 0.94, blue: 0.92) // #F2F0EA
    private let camYellow = Color(red: 0.96, green: 0.77, blue: 0.09) // #F5C518

    // Logarithmic binding so shutter speed feels smooth from 1/4000s to 1.0s
    private var logShutterBinding: Binding<Double> {
        Binding(
            get: { log10(max(cam.shutterSpeed, cam.minShutter)) },
            set: { cam.applyManualExposure(duration: pow(10, $0)) }
        )
    }

    var body: some View {
        ZStack {
            bgBlack.ignoresSafeArea()

            VStack(spacing: 12) {
                // 1. TOP STATUS HUD
                HStack {
                    Text(cam.isAutoExposure ? "AUTO" : "\(cam.formattedShutter) · ISO \(Int(cam.iso))")
                        .font(.system(size: 13, weight: .semibold, design: .monospaced))
                        .foregroundColor(cam.isAutoExposure ? offWhite : camYellow)

                    Spacer()

                    Button(action: { cam.isRAWEnabled.toggle() }) {
                        Text("RAW")
                            .font(.system(size: 12, weight: .bold, design: .monospaced))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(cam.isRAWEnabled ? camYellow : Color.white.opacity(0.12))
                            .foregroundColor(cam.isRAWEnabled ? .black : offWhite)
                            .cornerRadius(4)
                    }

                    Button(action: {
                        cam.timerSeconds = (cam.timerSeconds == 0) ? 3 : (cam.timerSeconds == 3 ? 5 : 0)
                    }) {
                        Text(cam.timerSeconds == 0 ? "0s" : "\(cam.timerSeconds)s")
                            .font(.system(size: 12, weight: .bold, design: .monospaced))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(cam.timerSeconds > 0 ? camYellow : Color.white.opacity(0.12))
                            .foregroundColor(cam.timerSeconds > 0 ? .black : offWhite)
                            .cornerRadius(4)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 8)

                // 2. LIVE 4:3 VIEWFINDER
                ZStack {
                    CameraPreview(session: cam.session) { point in
                        cam.tapToFocus(at: point)
                    }
                    .aspectRatio(3.0 / 4.0, contentMode: .fit)
                    .clipped()
                    .cornerRadius(8)

                    if cam.countdownRemaining > 0 {
                        Text("\(cam.countdownRemaining)")
                            .font(.system(size: 72, weight: .bold, design: .monospaced))
                            .foregroundColor(camYellow)
                    }
                }

                // 3. CONTROL DECK (Side-by-Side SS & ISO + Focus)
                VStack(spacing: 10) {
                    HStack(spacing: 14) {
                        // Shutter Speed
                        VStack(alignment: .leading, spacing: 2) {
                            HStack {
                                Text("SS")
                                    .font(.system(size: 11, weight: .bold, design: .monospaced))
                                    .foregroundColor(offWhite.opacity(0.7))
                                Spacer()
                                Text(cam.formattedShutter)
                                    .font(.system(size: 11, weight: .bold, design: .monospaced))
                                    .foregroundColor(cam.isAutoExposure ? offWhite : camYellow)
                            }
                            Slider(value: logShutterBinding, in: log10(cam.minShutter)...log10(cam.maxShutter))
                                .tint(camYellow)
                        }

                        // ISO
                        VStack(alignment: .leading, spacing: 2) {
                            HStack {
                                Text("ISO")
                                    .font(.system(size: 11, weight: .bold, design: .monospaced))
                                    .foregroundColor(offWhite.opacity(0.7))
                                Spacer()
                                Text("\(Int(cam.iso))")
                                    .font(.system(size: 11, weight: .bold, design: .monospaced))
                                    .foregroundColor(cam.isAutoExposure ? offWhite : camYellow)
                            }
                            Slider(
                                value: Binding(get: { Double(cam.iso) }, set: { cam.applyManualExposure(newISO: Float($0)) }),
                                in: Double(cam.minISO)...Double(cam.maxISO)
                            )
                            .tint(camYellow)
                        }

                        // AUTO Reset
                        Button("AUTO") { cam.setAutoExposure() }
                            .font(.system(size: 11, weight: .bold, design: .monospaced))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 6)
                            .background(cam.isAutoExposure ? camYellow : Color.white.opacity(0.12))
                            .foregroundColor(cam.isAutoExposure ? .black : offWhite)
                            .cornerRadius(4)
                    }

                    // Focus Row (AF / MF + Infinity Zoom)
                    HStack(spacing: 10) {
                        Button(cam.isManualFocus ? "MF" : "AF") {
                            cam.setFocusMode(manual: !cam.isManualFocus)
                        }
                        .font(.system(size: 11, weight: .bold, design: .monospaced))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 5)
                        .background(cam.isManualFocus ? camYellow : Color.white.opacity(0.12))
                        .foregroundColor(cam.isManualFocus ? .black : offWhite)
                        .cornerRadius(4)

                        Slider(
                            value: Binding(get: { Double(cam.lensPosition) }, set: { cam.applyManualFocus(Float($0)) }),
                            in: (cam.isInfinityZoom ? 0.85 : 0.0)...1.0
                        )
                        .tint(camYellow)
                        .disabled(!cam.isManualFocus)
                        .opacity(cam.isManualFocus ? 1.0 : 0.35)

                        Button("∞") {
                            cam.isInfinityZoom.toggle()
                            if cam.isInfinityZoom {
                                cam.applyManualFocus(max(cam.lensPosition, 0.95))
                            }
                        }
                        .font(.system(size: 14, weight: .bold))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(cam.isInfinityZoom ? camYellow : Color.white.opacity(0.12))
                        .foregroundColor(cam.isInfinityZoom ? .black : offWhite)
                        .cornerRadius(4)
                    }
                }
                .padding(.horizontal, 16)

                // 4. BOTTOM SHUTTER BAR
                HStack {
                    // Last Photo Thumbnail
                    Group {
                        if let thumb = cam.lastThumbnail {
                            Image(uiImage: thumb)
                                .resizable()
                                .scaledToFill()
                        } else {
                            Color.white.opacity(0.1)
                        }
                    }
                    .frame(width: 44, height: 44)
                    .cornerRadius(6)
                    .clipped()

                    Spacer()

                    // Shutter Button
                    Button(action: { cam.triggerCapture() }) {
                        ZStack {
                            Circle()
                                .stroke(cam.countdownRemaining > 0 ? camYellow : offWhite, lineWidth: 3)
                                .frame(width: 68, height: 68)
                            Circle()
                                .fill(cam.countdownRemaining > 0 ? camYellow : offWhite)
                                .frame(width: 56, height: 56)
                        }
                    }

                    Spacer()

                    // Lens Switcher
                    Button(action: { cam.switchLens() }) {
                        Text(cam.activeLens)
                            .font(.system(size: 13, weight: .bold, design: .monospaced))
                            .frame(width: 44, height: 44)
                            .background(Color.white.opacity(0.12))
                            .foregroundColor(camYellow)
                            .clipShape(Circle())
                    }
                }
                .padding(.horizontal, 28)
                .padding(.bottom, 12)
            }
        }
        .preferredColorScheme(.dark)
    }
}
