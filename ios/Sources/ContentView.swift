import SwiftUI

struct ContentView: View {
    @State private var location = ""
    @State private var categories = "plumber, electrician, restaurant, barber, mechanic"
    @State private var radius = 10.0
    @State private var requireContact = true
    @State private var probe = true
    @State private var includeSocial = true
    @State private var leads: [Lead] = []
    @State private var status = ""
    @State private var busy = false

    var body: some View {
        NavigationStack {
            List {
                Section("Search") {
                    TextField("City, e.g. Austin, TX", text: $location)
                    TextField("Categories", text: $categories).textInputAutocapitalization(.never)
                    Stepper("Radius: \(Int(radius)) km", value: $radius, in: 1...50)
                    Toggle("Only leads with phone/email", isOn: $requireContact)
                    Toggle("Check for hidden websites", isOn: $probe)
                    Toggle("Include Facebook-only", isOn: $includeSocial)
                    Button(busy ? "Searching…" : "Find businesses") { Task { await search() } }
                        .disabled(busy || location.trimmingCharacters(in: .whitespaces).isEmpty)
                    if !status.isEmpty { Text(status).font(.footnote).foregroundStyle(.secondary) }
                }
                if !leads.isEmpty {
                    Section("\(leads.count) leads") {
                        ForEach(leads) { l in
                            VStack(alignment: .leading, spacing: 4) {
                                Text(l.name).font(.headline)
                                Text("\(l.status) · \(l.category)").font(.caption).foregroundStyle(.secondary)
                                if !l.address.isEmpty { Text(l.address).font(.caption) }
                                HStack(spacing: 16) {
                                    if !l.phone.isEmpty,
                                       let u = URL(string: "tel:" + l.phone.filter { $0.isNumber || $0 == "+" }) {
                                        Link("Call \(l.phone)", destination: u)
                                    }
                                    if let g = l.googleURL { Link("Check Google", destination: g) }
                                }.font(.subheadline)
                            }.padding(.vertical, 2)
                        }
                    }
                }
            }
            .navigationTitle("NoSite Finder")
            .toolbar {
                if !leads.isEmpty { ShareLink(item: Finder.csv(leads), preview: SharePreview("leads.csv")) }
            }
        }
    }

    func search() async {
        busy = true; leads = []
        defer { busy = false }
        let cats = categories.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces).lowercased() }.filter { !$0.isEmpty }
        do {
            leads = try await Finder.run(location: location, categories: cats, radiusKm: radius,
                                         requireContact: requireContact, probeDomains: probe,
                                         includeSocial: includeSocial) { status = $0 }
            status = leads.isEmpty ? "No leads found. Try a bigger radius or different categories." : "Done."
        } catch { status = error.localizedDescription }
    }
}
