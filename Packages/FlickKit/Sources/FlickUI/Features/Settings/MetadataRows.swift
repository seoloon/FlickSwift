import SwiftUI
import Observation
import FlickCore
import FlickCatalog

/// Settings › Metadata (`TmdbSettings.tsx`): the TMDB key behind person pages
/// (biographies, photos, filmographies). It lives in the keychain; the page
/// only knows whether one is saved. No view here.
@MainActor @Observable
final class MetadataSettingsModel {
    var key = ""
    private(set) var busy = false
    private(set) var error: String?
    @ObservationIgnored private let people: PeopleService
    @ObservationIgnored private let toast: (String) -> Void
    #if DEBUG
    /// `-FlickDemoTMDB connected`: the connected state without a key (captures).
    var demoConnected = false
    #endif

    init(people: PeopleService, toast: @escaping (String) -> Void) {
        self.people = people
        self.toast = toast
    }

    var connected: Bool {
        #if DEBUG
        if demoConnected { return true }
        #endif
        return people.tmdbConnected
    }

    /// "Test & Save" is off while a check runs or nothing is typed.
    var canSave: Bool { !busy && !key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    /// Checks the key with TMDB, then keeps it (the key is never stored when refused).
    func save() async {
        guard canSave else { return }
        busy = true
        error = nil
        defer { busy = false }
        do {
            try await people.setKey(key)
            key = ""
            toast(L("TMDB connected"))
        } catch {
            self.error = Self.message(error)
        }
    }

    func remove() {
        do {
            try people.removeKey()
            #if DEBUG
            demoConnected = false
            #endif
        } catch {
            toast(errorText(error))
        }
    }

    /// A refused key reads as the desktop words it; anything else as any error.
    static func message(_ error: FlickError) -> String {
        guard case .unauthorized = error else { return errorText(error) }
        return "\(L("The key was refused by TMDB.")) (\(error.code))"
    }
}

struct MetadataRows: View {
    @Environment(AppModel.self) private var app
    @State private var model: MetadataSettingsModel?

    var body: some View {
        let model = model ?? makeModel()
        MetadataGroup(model: model)
            .onAppear {
                self.model = model
                #if DEBUG
                if ProcessInfo.processInfo.arguments.contains("-FlickDemoTMDBConnected") { model.demoConnected = true }
                #endif
            }
    }

    private func makeModel() -> MetadataSettingsModel {
        MetadataSettingsModel(people: app.people, toast: { app.show($0) })
    }
}

private struct MetadataGroup: View {
    @Bindable var model: MetadataSettingsModel

    var body: some View {
        SettingsGroup(L("TMDB")) {
            if model.connected {
                InfoRow(L("TMDB"), value: L("Connected"))
                HStack {
                    FlickButton(L("Remove Key"), variant: .danger, size: .sm) { model.remove() }
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
            } else {
                VStack(alignment: .leading, spacing: 16) {
                    Text(L("Free key at themoviedb.org › Settings › API. Used for biographies, photos and filmographies on person pages."))
                        .font(.system(size: 15))
                        .lineSpacing(4)
                        .foregroundStyle(Theme.mutedForeground)
                    FlickTextField(L("API key or read access token"), text: $model.key, kind: .password) { Task { await model.save() } }
                    if let error = model.error {
                        Notice(tone: .error) { Text(error) }
                    }
                    HStack {
                        FlickButton(L("Test & Save"), variant: .primary) { Task { await model.save() } }
                            .disabled(!model.canSave)
                        Spacer(minLength: 0)
                    }
                }
                .padding(16)
            }
        } note: {
            TMDBAttribution(textOpacity: 0.55)
        }
    }
}
