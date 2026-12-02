import SwiftUI
import Photos

struct ContentView: View {
    @StateObject private var model = LibraryViewModel()
    @State private var offset = CGSize.zero
    @State private var preview: UIImage?
    @State private var previewID: String?

    var body: some View {
        VStack(spacing: 12) {
            HStack {
                Text("SWIPECLEAN").font(.headline).tracking(3)
                Spacer()
                Button { model.showingSummary = true } label: {
                    Label("Revisar (\(model.deleteIDs.count))", systemImage: "trash")
                }.tint(.orange)
            }.padding(.horizontal)
            if model.loading {
                Spacer(); ProgressView("Cargando fototeca…"); Spacer()
            } else if !model.authorized {
                Spacer()
                Text("Necesitamos acceso completo a Fotos").font(.title2).multilineTextAlignment(.center)
                Button("Solicitar permiso") { Task { await model.load() } }.buttonStyle(.borderedProminent)
                Text("Si elegiste acceso limitado, cámbialo en Ajustes > Privacidad y seguridad > Fotos > SwipeClean.")
                    .font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
                Spacer()
            } else {
                HStack {
                    Text("\(model.reviewedCount) revisadas · \(model.items.count) archivos")
                        .font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Button(model.analyzing ? "Analizando…" : "Analizar") { model.analyze() }
                        .disabled(model.analyzing)
                }.padding(.horizontal)
                if model.analyzing { ProgressView(value: model.analysisProgress).padding(.horizontal) }
                Picker("Filtro", selection: Binding(get: { model.filter }, set: { model.changeFilter($0) })) {
                    ForEach(LibraryViewModel.Filter.allCases) { Text($0.rawValue).tag($0) }
                }.pickerStyle(.menu).tint(.white)
                GeometryReader { geometry in
                    ZStack {
                        RoundedRectangle(cornerRadius: 20).fill(Color(white: 0.12))
                        if let current = model.current {
                            if previewID == current.id, let preview {
                                Image(uiImage: preview).resizable().scaledToFit()
                                    .frame(width: geometry.size.width, height: geometry.size.height)
                                    .clipped()
                            } else { ProgressView() }
                            VStack {
                                Spacer()
                                if current.asset.mediaType == .video {
                                    Label("Vídeo · \(Int(current.asset.duration)) s", systemImage: "video.fill")
                                        .padding(8).background(.black.opacity(0.7), in: Capsule())
                                }
                            }.padding()
                        } else {
                            Text("¡Revisión completada para este filtro!").multilineTextAlignment(.center)
                        }
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 20))
                    .offset(offset)
                    .gesture(DragGesture(minimumDistance: 30)
                        .onChanged { offset = $0.translation }
                        .onEnded { value in
                            if value.translation.width > 100 { model.choose(.keep) }
                            else if value.translation.width < -100 { model.choose(.delete) }
                            else if value.translation.height > 100 { model.choose(.later) }
                            offset = .zero
                        })
                }.padding(.horizontal, 12)
                HStack(spacing: 12) {
                    action("Eliminar", "trash.fill", .red) { model.choose(.delete) }
                    action("Deshacer", "arrow.uturn.backward", .gray) { model.undo() }
                    action("Conservar", "heart.fill", .green) { model.choose(.keep) }
                }.padding(.horizontal)
                Button("Omitir y revisar más tarde") { model.choose(.later) }
                    .font(.footnote).padding(.bottom, 8)
            }
        }
        .background(Color.black)
        .task { await model.load() }
        .task(id: model.current?.id) {
            guard let item = model.current else { preview = nil; previewID = nil; return }
            preview = nil
            previewID = item.id
            let image = await PhotoKitService.shared.thumbnail(item.asset)
            if model.current?.id == item.id { preview = image }
        }
        .sheet(isPresented: $model.showingSummary) { SummaryView(model: model) }
        .alert("Error", isPresented: Binding(get: { model.errorMessage != nil }, set: { if !$0 { model.errorMessage = nil } })) {
            Button("Aceptar") { model.errorMessage = nil }
        } message: { Text(model.errorMessage ?? "") }
    }
    private func action(_ title: String, _ symbol: String, _ color: Color, perform: @escaping () -> Void) -> some View {
        Button(action: perform) {
            VStack(spacing: 6) { Image(systemName: symbol).font(.title2); Text(title).font(.caption).bold() }
                .frame(maxWidth: .infinity).frame(height: 65)
        }.buttonStyle(.borderedProminent).tint(color)
    }
}

struct SummaryView: View {
    @ObservedObject var model: LibraryViewModel
    @Environment(\.dismiss) private var dismiss
    @State private var confirm = false
    var body: some View {
        NavigationStack {
            VStack(spacing: 20) {
                Image(systemName: "trash.circle").font(.system(size: 65)).foregroundStyle(.orange)
                Text("\(model.deleteIDs.count) archivos marcados").font(.title2).bold()
                Text("Tamaño estimado: \(ByteCountFormatter.string(fromByteCount: model.pendingBytes, countStyle: .file))")
                Text("Solo se eliminarán los archivos que marcaste. iOS pedirá confirmación. Se conservarán temporalmente en Eliminado recientemente, según la configuración del sistema.")
                    .multilineTextAlignment(.center).foregroundStyle(.secondary)
                Button("Eliminar de Fotos") { confirm = true }
                    .buttonStyle(.borderedProminent).tint(.red).disabled(model.deleteIDs.isEmpty)
                Spacer()
            }.padding()
            .navigationTitle("Resumen").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Cerrar") { dismiss() } } }
            .confirmationDialog("¿Eliminar realmente los archivos seleccionados?", isPresented: $confirm, titleVisibility: .visible) {
                Button("Solicitar eliminación a iOS", role: .destructive) {
                    Task { await model.deleteSelected() }
                }
            }
        }
    }
}
