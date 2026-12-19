import SwiftUI

private let neon = Color(red: 0.0, green: 0.92, blue: 1.0)
private let violet = Color(red: 0.62, green: 0.25, blue: 1.0)
private let hot = Color(red: 1.0, green: 0.18, blue: 0.49)
private let presets = ["plumber", "electrician", "hvac", "roofer", "landscaper", "restaurant", "cafe", "barber",
                       "hair salon", "nail salon", "mechanic", "bakery", "florist", "gym", "dentist", "tattoo"]

private var neonGradient: LinearGradient {
    LinearGradient(colors: [neon, violet], startPoint: .leading, endPoint: .trailing)
}

private extension View {
    func card() -> some View {
        self.padding(16)
            .background(Color.black.opacity(0.55))
            .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous)
                .stroke(LinearGradient(colors: [neon.opacity(0.55), violet.opacity(0.15)],
                                       startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 1))
    }
    func label() -> some View {
        self.font(.system(size: 11, weight: .bold, design: .monospaced)).tracking(2).foregroundColor(.white.opacity(0.45))
    }
}

struct ContentView: View {
    @State private var location = ""
    @State private var selected: Set<String> = ["plumber", "electrician", "restaurant", "barber", "mechanic"]
    @State private var custom = ""
    @State private var radius = 10.0
    @State private var requireContact = true
    @State private var probe = true
    @State private var includeSocial = true
    @State private var strict = true
    @State private var showOptions = false
    @State private var leads: [Lead] = []
    @State private var status = ""
    @State private var busy = false
    @State private var searched = false

    var body: some View {
        ZStack {
            background
            ScrollView {
                VStack(spacing: 18) {
                    header
                    searchCard
                    searchButton
                    if busy || (!status.isEmpty && leads.isEmpty) { statusLine }
                    if !leads.isEmpty {
                        resultsHeader
                        ForEach(Array(leads.enumerated()), id: \.element.id) { i, l in LeadCard(rank: i + 1, lead: l) }
                    } else if searched && !busy { emptyState }
                }
                .padding(.horizontal, 18).padding(.top, 8).padding(.bottom, 40)
            }
            .scrollDismissesKeyboard(.interactively)
        }
        .preferredColorScheme(.dark)
    }

    private var background: some View {
        ZStack {
            Color(red: 0.02, green: 0.01, blue: 0.04)
            Circle().fill(violet.opacity(0.40)).frame(width: 340, height: 340).blur(radius: 100).offset(x: -130, y: -280)
            Circle().fill(neon.opacity(0.22)).frame(width: 320, height: 320).blur(radius: 110).offset(x: 150, y: 330)
        }
        .ignoresSafeArea().allowsHitTesting(false)
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("NOSITE")
                .font(.system(size: 44, weight: .black, design: .rounded))
                .foregroundStyle(neonGradient)
                .shadow(color: neon.opacity(0.55), radius: 14)
            Text("FIND WHO'S OFFLINE. SELL THEM THE WEB.").label()
        }
        .frame(maxWidth: .infinity, alignment: .leading).padding(.top, 14)
    }

    private var searchCard: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("TARGET AREA").label()
            HStack(spacing: 10) {
                Image(systemName: "scope").foregroundColor(neon)
                TextField("", text: $location,
                          prompt: Text("City, e.g. Austin, TX").foregroundColor(.white.opacity(0.35)))
                    .font(.system(size: 16, weight: .semibold))
                    .submitLabel(.search)
                    .onSubmit { startSearch() }
            }
            .padding(14).background(Color.white.opacity(0.06))
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(neon.opacity(0.25), lineWidth: 1))

            Text("NICHE").label()
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 96), spacing: 8)], spacing: 8) {
                ForEach(presets, id: \.self) { c in
                    let on = selected.contains(c)
                    Button {
                        if on { selected.remove(c) } else { selected.insert(c) }
                    } label: {
                        Text(c.uppercased()).font(.system(size: 11, weight: .heavy, design: .rounded)).tracking(0.5)
                            .lineLimit(1).minimumScaleFactor(0.7)
                            .frame(maxWidth: .infinity).padding(.vertical, 10)
                            .background(on ? AnyShapeStyle(neonGradient) : AnyShapeStyle(Color.white.opacity(0.05)))
                            .foregroundColor(on ? .black : .white.opacity(0.7))
                            .clipShape(Capsule())
                            .overlay(Capsule().stroke(on ? Color.clear : Color.white.opacity(0.12), lineWidth: 1))
                            .shadow(color: on ? neon.opacity(0.45) : .clear, radius: 8)
                    }
                }
            }

            DisclosureGroup(isExpanded: $showOptions) {
                VStack(alignment: .leading, spacing: 14) {
                    HStack(spacing: 10) {
                        Image(systemName: "tag").foregroundColor(.white.opacity(0.5))
                        TextField("", text: $custom,
                                  prompt: Text("Custom: shop=bakery").foregroundColor(.white.opacity(0.35)))
                            .textInputAutocapitalization(.never).autocorrectionDisabled()
                    }
                    .padding(12).background(Color.white.opacity(0.06))
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Radius: \(Int(radius)) km").font(.subheadline)
                        Slider(value: $radius, in: 1...50, step: 1).tint(neon)
                    }
                    Toggle("Only leads with phone or email", isOn: $requireContact)
                    Toggle("Verify with web search", isOn: $probe)
                    Toggle("Only show verified (recommended)", isOn: $strict)
                    Toggle("Include Facebook-only", isOn: $includeSocial)
                }
                .tint(neon).font(.subheadline).padding(.top, 12)
            } label: {
                Text("ADVANCED").label()
            }
            .tint(.white.opacity(0.6))
        }
        .card()
    }

    private var searchButton: some View {
        Button { startSearch() } label: {
            HStack(spacing: 10) {
                if busy { ProgressView().tint(.black) }
                Text(busy ? "HUNTING…" : "HUNT LEADS")
                    .font(.system(size: 18, weight: .black, design: .rounded)).tracking(2)
            }
            .frame(maxWidth: .infinity).padding(.vertical, 17)
            .background(neonGradient)
            .foregroundColor(.black)
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .shadow(color: neon.opacity(canSearch ? 0.55 : 0), radius: 16, y: 4)
            .opacity(canSearch ? 1 : 0.4)
        }
        .disabled(!canSearch)
    }

    private var statusLine: some View {
        Text(status.uppercased()).label().multilineTextAlignment(.center).frame(maxWidth: .infinity)
    }

    private var resultsHeader: some View {
        HStack {
            Text("\(leads.count) TARGETS").font(.system(size: 20, weight: .black, design: .rounded))
                .foregroundStyle(neonGradient)
            Spacer()
            ShareLink(item: Finder.csv(leads), preview: SharePreview("leads.csv")) {
                Label("EXPORT", systemImage: "square.and.arrow.up")
                    .font(.system(size: 12, weight: .bold, design: .monospaced))
            }.tint(neon)
        }
        .padding(.top, 8)
    }

    private var emptyState: some View {
        VStack(spacing: 10) {
            Image(systemName: "eye.slash").font(.largeTitle).foregroundColor(.white.opacity(0.3))
            Text("NOTHING FOUND").font(.system(size: 16, weight: .black, design: .rounded))
            Text(status.isEmpty ? "Try a bigger radius or different niches." : status)
                .font(.footnote).foregroundColor(.white.opacity(0.5)).multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity).padding(.vertical, 30).card()
    }

    private var canSearch: Bool { !busy && !location.trimmingCharacters(in: .whitespaces).isEmpty }

    private func startSearch() {
        guard canSearch else { return }
        Task { await search() }
    }

    private func search() async {
        busy = true; leads = []; status = ""; searched = false
        defer { busy = false; searched = true }
        var cats = Array(selected)
        cats += custom.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces).lowercased() }.filter { !$0.isEmpty }
        do {
            leads = try await Finder.run(location: location, categories: cats, radiusKm: radius,
                                         requireContact: requireContact, probeDomains: probe,
                                         includeSocial: includeSocial, strict: strict) { status = $0 }
            status = leads.isEmpty ? "Nothing verified. Try a bigger radius, or wait a minute if web search got rate-limited, or turn off Only show verified." : ""
        } catch { status = error.localizedDescription }
    }
}

struct LeadCard: View {
    let rank: Int
    let lead: Lead

    private var badge: (String, Color) {
        switch lead.status {
        case "likely_no_site": return ("VERIFIED NO SITE", Color.green)
        case "no_site": return ("NO SITE", Color.green)
        case "social_only": return ("FB ONLY", Color.orange)
        case "dead_site": return ("DEAD SITE", hot)
        default: return ("UNVERIFIED", Color.yellow)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 10) {
                Text(String(format: "%02d", rank))
                    .font(.system(size: 13, weight: .black, design: .monospaced)).foregroundColor(neon)
                Text(lead.name).font(.system(size: 17, weight: .bold, design: .rounded))
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 6)
            }
            HStack(spacing: 8) {
                tag(badge.0, badge.1)
                tag("AURA \(lead.score)", violet)
            }
            if !lead.category.isEmpty || !lead.address.isEmpty {
                Text([lead.category.capitalized, lead.address].filter { !$0.isEmpty }.joined(separator: " · "))
                    .font(.footnote).foregroundColor(.white.opacity(0.5))
            }
            HStack(spacing: 10) {
                if !lead.phone.isEmpty,
                   let u = URL(string: "tel:" + lead.phone.filter { $0.isNumber || $0 == "+" }) {
                    Link(destination: u) { pill("phone.fill", lead.phone, filled: true) }
                }
                if let g = lead.googleURL { Link(destination: g) { pill("globe", "Verify", filled: false) } }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
    }

    private func tag(_ text: String, _ color: Color) -> some View {
        Text(text).font(.system(size: 10, weight: .heavy, design: .monospaced)).tracking(1)
            .padding(.horizontal, 9).padding(.vertical, 4)
            .background(color.opacity(0.16)).foregroundColor(color).clipShape(Capsule())
            .overlay(Capsule().stroke(color.opacity(0.5), lineWidth: 1))
    }

    private func pill(_ icon: String, _ text: String, filled: Bool) -> some View {
        HStack(spacing: 6) {
            Image(systemName: icon).font(.caption)
            Text(text).font(.system(size: 14, weight: .bold, design: .rounded)).lineLimit(1)
        }
        .padding(.horizontal, 14).padding(.vertical, 9)
        .background(filled ? AnyShapeStyle(neonGradient) : AnyShapeStyle(Color.white.opacity(0.07)))
        .foregroundColor(filled ? .black : .white)
        .clipShape(Capsule())
        .overlay(Capsule().stroke(filled ? Color.clear : Color.white.opacity(0.2), lineWidth: 1))
    }
}
