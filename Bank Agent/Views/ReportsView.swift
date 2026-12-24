//
//  ReportsView.swift
//  Bank Agent
//
//  Tax reports: generate CSV/PDF summaries, authenticated download and share sheet.
//

import SwiftUI

private struct ShareItem: Identifiable {
    let id = UUID()
    let url: URL
}

struct ShareSheet: UIViewControllerRepresentable {
    let items: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}

@MainActor
struct ReportsView: View {
    @EnvironmentObject private var app: AppContext

    @State private var reports: [ReportRow] = []
    @State private var loading = true
    @State private var generating = false
    @State private var downloadingId: String?
    @State private var shareItem: ShareItem?
    @State private var selectedYear = Calendar.current.component(.year, from: Date())
    @State private var format = "csv"
    @State private var scope = "all"

    private let scopes: [(value: String, label: String)] = [
        ("all", "All accounts"),
        ("bank", "Bank accounts"),
        ("invest", "Investments"),
        ("kids", "Kids accounts"),
    ]

    private var years: [Int] {
        let current = Calendar.current.component(.year, from: Date())
        return Array((current - 5...current).reversed())
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                SectionHeader("Generate report")
                generateForm

                SectionHeader("Reports")
                if loading && reports.isEmpty {
                    ProgressView().tint(.brand).frame(maxWidth: .infinity).padding(.top, 30)
                } else if reports.isEmpty {
                    Text("No reports yet. Generate a tax summary above.")
                        .font(.footnote)
                        .foregroundStyle(Color.secondaryText)
                } else {
                    ForEach(reports) { report in
                        reportRow(report)
                    }
                }
            }
            .padding(14)
            .padding(.bottom, 24)
        }
        .background(Color.appBackground)
        .refreshable { await load() }
        .navigationTitle("Tax Reports")
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
        .sheet(item: $shareItem) { item in
            ShareSheet(items: [item.url])
                .presentationDetents([.medium, .large])
        }
    }

    private var generateForm: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Tax year")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(Color.secondaryText)
                Spacer()
                Picker("Tax year", selection: $selectedYear) {
                    ForEach(years, id: \.self) { year in
                        Text(String(year)).tag(year)
                    }
                }
                .pickerStyle(.menu)
                .tint(.brand)
                .accessibilityLabel("Tax year")
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("Format")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(Color.secondaryText)
                Picker("Format", selection: $format) {
                    Text("CSV").tag("csv")
                    Text("PDF").tag("pdf")
                }
                .pickerStyle(.segmented)
                .accessibilityLabel("Report format")
            }

            HStack {
                Text("Scope")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(Color.secondaryText)
                Spacer()
                Picker("Scope", selection: $scope) {
                    ForEach(scopes, id: \.value) { option in
                        Text(option.label).tag(option.value)
                    }
                }
                .pickerStyle(.menu)
                .tint(.brand)
                .accessibilityLabel("Report scope")
            }

            Button {
                guard !generating else { return }
                generating = true
                Task {
                    await generate()
                    generating = false
                }
            } label: {
                if generating {
                    ProgressView().tint(.white)
                } else {
                    Text("Generate report")
                }
            }
            .buttonStyle(PrimaryButtonStyle())
            .disabled(generating)
            .accessibilityLabel("Generate tax report")
        }
        .card(padding: 14)
    }

    private func reportRow(_ report: ReportRow) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Image(systemName: report.format.lowercased() == "pdf" ? "doc.richtext" : "tablecells")
                    .foregroundStyle(Color.brand)
                Text(report.filename)
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(Color.primaryText)
                    .lineLimit(1)
                Spacer()
                Text(report.format.uppercased())
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(Color.brand)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(Color.brandSoft, in: Capsule())
            }
            Text("\(scopeLabel(report.scope)) · \(report.year) · \(Format.bytes(report.sizeBytes)) · \(Format.epochLabel(report.createdAt))")
                .font(.caption)
                .foregroundStyle(Color.secondaryText)

            Button {
                guard downloadingId == nil else { return }
                downloadingId = report.id
                Task {
                    await download(report)
                    downloadingId = nil
                }
            } label: {
                if downloadingId == report.id {
                    HStack(spacing: 6) {
                        ProgressView().controlSize(.mini)
                        Text("Preparing…")
                    }
                } else {
                    Label("Download & share", systemImage: "square.and.arrow.up")
                }
            }
            .font(.footnote.weight(.semibold))
            .foregroundStyle(Color.brand)
            .disabled(downloadingId != nil)
            .accessibilityLabel("Download and share \(report.filename)")
        }
        .card(padding: 13)
    }

    private func scopeLabel(_ value: String) -> String {
        scopes.first(where: { $0.value == value })?.label ?? value
    }

    // MARK: Actions

    private func load() async {
        guard let user = app.userId else { return }
        do {
            reports = try await app.backend.listReports(userId: user)
        } catch {
            app.showToast("Could not load reports")
        }
        loading = false
    }

    private func generate() async {
        guard let user = app.userId else { return }
        do {
            let created = try await app.backend.generateTaxReport(
                userId: user,
                year: selectedYear,
                format: format,
                scope: scope
            )
            app.showToast("Generated \(created.filename)")
            await load()
        } catch {
            app.showToast(error.localizedDescription)
        }
    }

    private func download(_ report: ReportRow) async {
        guard let user = app.userId else { return }
        do {
            let data = try await app.backend.downloadReport(id: report.id, userId: user)
            let directory = FileManager.default.temporaryDirectory
                .appendingPathComponent("bankagent-reports", isDirectory: true)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let url = directory.appendingPathComponent(report.filename)
            try data.write(to: url, options: .atomic)
            shareItem = ShareItem(url: url)
        } catch {
            app.showToast("Download failed: \(error.localizedDescription)")
        }
    }
}
