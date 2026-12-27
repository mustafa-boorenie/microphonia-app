import Combine
import StoreKit
import SwiftUI

private enum Tip: String, CaseIterable {
  case small = "microphonia.tip.small"
  case medium = "microphonia.tip.medium"
  case large = "microphonia.tip.large"

  var title: LocalizedStringKey {
    switch self {
    case .small: "small tip."
    case .medium: "medium tip."
    case .large: "large tip."
    }
  }
}

@MainActor final class MakerTipStore: ObservableObject {
  @Published private(set) var purchasing = false
  @Published private(set) var message: String?
  private var requestedID: String?
  private var finished = Set<UInt64>()
  private var updates: Task<Void, Never>?

  var canPurchase: Bool { !purchasing && requestedID == nil }

  init() {
    updates = Task { [weak self] in
      for await result in StoreKit.Transaction.updates { await self?.receive(result) }
    }
    Task { [weak self] in
      for await result in StoreKit.Transaction.unfinished { await self?.receive(result) }
    }
  }

  deinit { updates?.cancel() }

  func buy(_ product: Product, using purchase: PurchaseAction) async {
    guard canPurchase, Tip(rawValue: product.id) != nil, product.type == .consumable else { return }
    guard AppStore.canMakePayments else {
      message = "in-app purchases are disabled on this device."
      return
    }
    purchasing = true
    requestedID = product.id
    message = nil
    defer { purchasing = false }
    do {
      switch try await purchase(product) {
      case .success(let result): await receive(result)
      case .pending:
        // Approval can also arrive through updates while the purchase sheet closes.
        if requestedID == product.id {
          message = "your tip is waiting for approval. you don’t need to send it again."
        }
        return
      case .userCancelled: message = "tip cancelled."
      @unknown default: message = "couldn’t confirm your tip. check your purchase history before trying again."
      }
    } catch StoreKitError.userCancelled {
      message = "tip cancelled."
    } catch Product.PurchaseError.purchaseNotAllowed {
      message = "in-app purchases are disabled on this device."
    } catch {
      message = "couldn’t confirm your tip. check your purchase history before trying again."
    }
    requestedID = nil
  }

  private func receive(_ result: VerificationResult<StoreKit.Transaction>) async {
    guard case .verified(let transaction) = result else {
      if requestedID == result.unsafePayloadValue.productID {
        message = "couldn’t verify your tip. check your purchase history in the app store."
      }
      return
    }
    guard transaction.productType == .consumable, Tip(rawValue: transaction.productID) != nil,
          transaction.revocationDate == nil else { return }
    // The purchase result, launch recovery and updates can deliver the same tip.
    // Claim its id before suspending, without keeping a purchase history on disk.
    guard finished.insert(transaction.id).inserted else { return }
    if requestedID == nil || requestedID == transaction.productID {
      requestedID = nil
      message = "thank you for supporting microphonia."
    }
    await transaction.finish()
  }
}

struct PrivacyPolicyLink: View {
  var body: some View {
    Link(destination: URL(string: "https://github.com/mustafa-boorenie/microphonia-app/blob/main/PRIVACY.md")!) {
      Label("privacy policy.", systemImage: "arrow.up.right.square")
    }
    .accessibilityHint("opens the privacy policy on github.")
  }
}

struct MakerTips: View {
  @EnvironmentObject private var store: MakerTipStore
  @Environment(\.purchase) private var purchase
  @State private var products: [Product]?
  @State private var restricted = false
  @State private var reload = 0
  @State private var selection: Product?

  var body: some View {
    Section {
      Text("microphonia is free. if it helps you, you can leave a tip. tips are optional, never renew and don’t unlock any features.")
        .font(.callout)
    }
    Section {
      if restricted {
        Text("in-app purchases are disabled on this device.")
        retry
      } else if let products {
        ForEach(Tip.allCases, id: \.self) { tip in
          if let product = products.first(where: { $0.id == tip.rawValue }) {
            Button { selection = product } label: {
              LabeledContent(tip.title) {
                Text(verbatim: product.displayPrice).fontWeight(.semibold).foregroundStyle(.primary)
              }
              .frame(minHeight: 44).contentShape(Rectangle())
            }
            .accessibilityElement(children: .combine)
            .accessibilityHint("asks you to confirm a one-time tip.")
            .disabled(!store.canPurchase)
          }
        }
        if products.count < Tip.allCases.count {
          Text(products.isEmpty ? "tips are unavailable right now." : "some tips are unavailable right now.")
            .foregroundStyle(.secondary)
          retry
        }
      } else {
        ProgressView("loading tips.")
      }
    } header: {
      Text("one-time tips.")
    } footer: {
      if store.purchasing {
        ProgressView("sending tip.")
      } else if let message = store.message {
        Text(message)
      }
    }
    .textCase(nil)
    .task(id: reload) { await load() }
    .onChange(of: store.message) { _, message in
      if let message { AccessibilityNotification.Announcement(message).post() }
    }
    .confirmationDialog(
      "one-time tip.", isPresented: Binding(get: { selection != nil }, set: { if !$0 { selection = nil } }),
      titleVisibility: .visible, presenting: selection
    ) { product in
      Button("send \(product.displayPrice).") {
        Task { await store.buy(product, using: purchase) }
      }
      Button("cancel.", role: .cancel) {}
    } message: { _ in
      Text("this is an optional purchase. it won’t renew.")
    }
    Section { PrivacyPolicyLink() }
  }

  private var retry: some View {
    Button("try again.") { reload += 1 }.disabled(store.purchasing)
  }

  private func load() async {
    restricted = !AppStore.canMakePayments
    guard !restricted else { return }
    products = nil
    do {
      let offers = try await Product.products(for: Tip.allCases.map(\.rawValue))
      guard !Task.isCancelled else { return }
      products = offers.filter { $0.type == .consumable && Tip(rawValue: $0.id) != nil }
    } catch {
      if !Task.isCancelled { products = [] }
    }
  }
}
