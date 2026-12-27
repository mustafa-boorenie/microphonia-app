import SwiftUI

private extension View {
  @ViewBuilder func insightSurface() -> some View {
    #if os(iOS)
      background(PhoneTheme.card, in: RoundedRectangle(cornerRadius: PhoneTheme.radius))
    #else
      surface()
    #endif
  }
}

struct Insights: View {
  @EnvironmentObject private var s: Studio
  @Environment(\.scenePhase) private var phase
  @State private var reveal = false
  private var activity: ActivitySummary { s.activity }
  #if os(iOS)
    private let colors: [Color] = [
      .primary, .primary.opacity(0.82), .primary.opacity(0.67),
      .primary.opacity(0.52), .primary.opacity(0.37), .primary.opacity(0.22),
    ]
  #else
    private let colors: [Color] = [
      Color(red: 0.49, green: 0.8, blue: 0.74), Color(red: 0.37, green: 0.64, blue: 0.97),
      Color(red: 0.75, green: 0.58, blue: 0.86), .orange, .pink, .gray,
    ]
  #endif
  var body: some View {
    GeometryReader { size in
      ScrollView {
        VStack(alignment: .leading, spacing: 20) {
          #if os(iOS)
            profile
            week
            DisclosureGroup {
              destinations.padding(.top, 12)
            } label: {
              HStack {
                Text("destinations.").font(.headline)
                Spacer()
                Text("\(activity.knownDestinations) clips.").font(.callout).foregroundStyle(.secondary)
              }
            }.padding(20).insightSurface()
          #else
            Text("your dictations.").font(.system(size: 25, weight: .semibold, design: .rounded))
            let split = size.size.width > 810
            let pair =
              split
              ? AnyLayout(HStackLayout(alignment: .top, spacing: 18))
              : AnyLayout(VStackLayout(spacing: 18))
            pair {
              profile
              destinations.frame(width: split ? 262 : nil)
            }
            week
          #endif
          Text(
            "based on saved history on this device. deleting a dictation removes it from these insights. word counts use the original transcript."
          ).font(.caption).foregroundStyle(.secondary)
        }.frame(maxWidth: 970).padding(size.size.width < 600 ? 16 : 34).frame(maxWidth: .infinity)
      }
    }
    #if os(iOS)
      .background(PhoneTheme.paper).tint(.primary)
    #endif
    .onDisappear { reveal = false }
    .onChange(of: phase) { _, value in if value != .active { reveal = false } }
  }

  private var profile: some View {
    VStack(alignment: .leading, spacing: 20) {
      HStack(alignment: .top) {
        VStack(alignment: .leading, spacing: 12) {
          Text("voice profile.").font(.headline)
          Text(activity.profile).font(.system(size: 30, design: .serif)).fixedSize(
            horizontal: false, vertical: true)
          Text(activity.observation).font(.body).lineSpacing(4).foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
        }.frame(maxWidth: .infinity, alignment: .leading)
        Image("voice-profile").resizable().scaledToFit().frame(
          minWidth: 74, idealWidth: 128, maxWidth: 145
        )
        .accessibilityHidden(true)
        #if os(iOS)
          .grayscale(1)
        #endif
      }
      HStack {
        Text("your language.").font(.subheadline.weight(.semibold))
        Spacer()
        Button(reveal ? "hide words." : "reveal words.", systemImage: reveal ? "eye.slash" : "eye") {
          reveal.toggle()
        }
        .buttonStyle(.borderless).font(.callout)
      }
      #if os(iOS)
        if reveal { VStack(alignment: .leading, spacing: 12) { findings } }
      #else
        ViewThatFits(in: .horizontal) {
          HStack(alignment: .top, spacing: 10) { findings }.fixedSize(
            horizontal: true, vertical: false)
          VStack(alignment: .leading, spacing: 12) { findings }
        }
      #endif
      VStack(alignment: .leading, spacing: 8) {
        HStack {
          Text("word milestone.").fontWeight(.medium)
          Spacer()
          let goal = (activity.wordCount / 1000 + 1) * 1000
          Text("\(activity.wordCount.formatted()) of \(goal.formatted()).").foregroundStyle(
            .secondary)
        }.font(.caption)
        ProgressView(value: Double(activity.wordCount % 1000), total: 1000).accessibilityLabel(
          "word milestone.")
      }
    }.padding(22).frame(maxWidth: .infinity, alignment: .leading).insightSurface()
  }
  @ViewBuilder private var findings: some View {
    finding("catchphrase.", activity.catchphrase)
    finding("most used word.", activity.commonWord)
    finding("most corrected.", activity.correction)
  }
  private func finding(_ label: String, _ value: String?) -> some View {
    VStack(alignment: .leading, spacing: 7) {
      Text(label).foregroundStyle(.secondary).font(.callout)
      if reveal {
        Text(value ?? "no pattern yet.").fontWeight(.medium).lineLimit(2).privacySensitive()
      } else {
        RoundedRectangle(cornerRadius: 5).fill(Color.primary.opacity(0.25)).frame(
          width: 94, height: 12
        ).blur(radius: 3)
          .accessibilityLabel("hidden.")
      }
    }.frame(minWidth: 118, alignment: .leading)
  }
  private var shown: [ActivitySummary.Destination] {
    let apps = activity.destinations
    guard apps.count > 6 else { return apps }
    return Array(apps.prefix(5)) + [
      .init(name: "other.", count: apps.dropFirst(5).reduce(0) { $0 + $1.count })
    ]
  }
  private var destinations: some View {
    let rows = shown
    let count = activity.knownDestinations
    return VStack(alignment: .leading, spacing: 17) {
      #if os(macOS)
        HStack {
          Text("destinations.").font(.headline)
          Spacer()
          Text("\(count) clips.").foregroundStyle(.secondary).font(.callout)
        }
      #endif
      if count == 0 {
        Text(
          "new dictations will show where you use your voice. older clips without a destination stay out of this breakdown."
        ).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
      } else {
        GeometryReader { geo in
          HStack(spacing: 0) {
            ForEach(rows.indices, id: \.self) { i in
              Rectangle().fill(colors[i]).frame(
                width: geo.size.width * CGFloat(rows[i].count)
                  / CGFloat(count))
            }
          }.clipShape(Capsule())
        }.frame(height: 10).accessibilityHidden(true)
        ForEach(rows.indices, id: \.self) { i in
          let dest = rows[i]
          let fraction = Double(dest.count) / Double(count)
          HStack {
            RoundedRectangle(cornerRadius: 2).fill(colors[i]).frame(width: 10, height: 10)
            // App names stay as written; our own destinations are interface copy.
            let label = DictationMode.destinationLabel(dest.name)
            Text(label == dest.name ? label : label + ".").lineLimit(1)
            Spacer()
            Text(
              fraction < 0.01 ? "<1%" : fraction.formatted(.percent.precision(.fractionLength(0)))
            )
            .monospacedDigit().foregroundStyle(.secondary)
          }.accessibilityElement(children: .combine).help("\(dest.count) dictations.")
        }
      }
      Divider()
      Label("only saved on this device.", systemImage: "lock").font(.caption).foregroundStyle(
        .secondary)
    }
    #if os(macOS)
      .padding(21).frame(maxWidth: .infinity, alignment: .leading).surface()
    #endif
  }
  private var week: some View {
    VStack(alignment: .leading, spacing: 18) {
      HStack {
        Text("last seven days.").font(.headline)
        Spacer()
        Text("\(activity.week.reduce(0){$0+$1.words}) words.").foregroundStyle(.secondary)
      }
      let peak = max(1, activity.week.map(\.words).max() ?? 1)
      HStack(alignment: .bottom, spacing: 12) {
        ForEach(activity.week) { day in
          VStack(spacing: 8) {
            Text(day.words.formatted(.number.notation(.compactName))).font(.caption)
              .monospacedDigit()
            RoundedRectangle(cornerRadius: 5).fill(
              day.words == 0 ? Color.secondary.opacity(0.25) : colors[2]
            )
            .frame(maxWidth: 46).frame(height: max(3, 76 * CGFloat(day.words) / CGFloat(peak)))
            Text(day.id, format: .dateTime.weekday(.abbreviated)).foregroundStyle(.secondary).font(
              .caption)
          }.frame(maxWidth: .infinity).accessibilityElement(children: .ignore)
            .accessibilityLabel("\(day.id.formatted(date:.long,time:.omitted)), \(day.words) words.")
        }
      }.frame(minHeight: 116, alignment: .bottom)
      if let speed = activity.wordsPerMinute {
        Divider()
        Label("average speaking pace · \(speed) words per minute.", systemImage: "waveform").font(
          .callout
        ).foregroundStyle(.secondary)
      }
    }.padding(20).insightSurface()
  }
}
