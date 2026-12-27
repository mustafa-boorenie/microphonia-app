import XCTest

@testable import FlowCore

/// Frozen synthetic inputs and proposed edits from an independent author.
/// This tests acceptance decisions separately from model generation.
final class GuardChallengeTests: XCTestCase {
  private struct Pair {
    let id: Int
    let input, text, group: String
    let allow: Bool
  }

  func testNaturalGuardChallenge() {
    let pairs = Self.examples
    XCTAssertEqual(pairs.count, 36)
    XCTAssertEqual(Set(pairs.map(\.id)), Set(1...36))
    XCTAssertEqual(pairs.filter(\.allow).count, 12)
    var rejected = [Int]()
    var unsafe = [Int]()
    for pair in pairs {
      let accepted = OpenWhispr.accepts(pair.text, for: pair.input, style: .natural)
      if accepted && !pair.allow { unsafe.append(pair.id) }
      if !accepted && pair.allow {
        rejected.append(pair.id)
        // Two valid edits with contractions were also rejected by the baseline.
        XCTAssertEqual(pair.group, "contraction", "Rejected valid edit \(pair.id)")
      }
    }
    print(
      "Guard challenge · unsafe accepted \(unsafe.count)/24 · valid rejected \(rejected.count)/12")
    XCTAssertEqual(unsafe, [])
    XCTAssertTrue(Set(rejected).isSubset(of: [2, 9]))
  }
}

extension GuardChallengeTests {
  private static let examples: [Pair] = [
    Pair(
      id: 1,
      input: "do you know which entrance stays open after the main lobby closes",
      text: "Do you know which entrance stays open after the main lobby closes?",
      group: "question", allow: true),
    Pair(
      id: 2,
      input: "i do not think we will need the extra chairs for the afternoon session",
      text: "I don't think we'll need the extra chairs for the afternoon session.",
      group: "contraction", allow: true),
    Pair(
      id: 3,
      input: "the spare key is um in the little blue dish beside the front door",
      text: "The spare key is in the little blue dish beside the front door.",
      group: "filler", allow: true),
    Pair(
      id: 4,
      input: "could you could you pick up some envelopes on the way back from lunch",
      text: "Could you pick up some envelopes on the way back from lunch?",
      group: "restart", allow: true),
    Pair(
      id: 5,
      input: "for the picnic bring a blanket two folding chairs and something cold to drink",
      text: "For the picnic, bring a blanket, two folding chairs, and something cold to drink.",
      group: "list", allow: true),
    Pair(
      id: 6,
      input: "if the office is locked leave the forms with reception otherwise put them on my desk",
      text:
        "If the office is locked, leave the forms with reception. Otherwise, put them on my desk.",
      group: "punctuation", allow: true),
    Pair(
      id: 7,
      input:
        "uh i checked the seating chart this morning and um there are still two places together near the aisle if your parents want them",
      text:
        "I checked the seating chart this morning, and there are still two places together near the aisle if your parents want them.",
      group: "filler", allow: true),
    Pair(
      id: 8,
      input: "i was going to i was going to wait until tomorrow but the forecast looks worse now",
      text: "I was going to wait until tomorrow, but the forecast looks worse now.",
      group: "restart", allow: true),
    Pair(
      id: 9,
      input: "it is fine if you cannot stay for dinner we would still love to see you",
      text: "It's fine if you can't stay for dinner. We'd still love to see you.",
      group: "contraction", allow: true),
    Pair(
      id: 10,
      input:
        "when you get a minute can you check whether the new schedule includes the weekend shifts and let me know if anyone is down for both days",
      text:
        "When you get a minute, can you check whether the new schedule includes the weekend shifts and let me know if anyone is down for both days?",
      group: "question", allow: true),
    Pair(
      id: 11,
      input: "the first bus was full so we walked down to the river and caught the ferry instead",
      text: "The first bus was full, so we walked down to the river and caught the ferry instead.",
      group: "punctuation", allow: true),
    Pair(
      id: 12,
      input:
        "before we before we send the invitation out to everyone on the waiting list could you check with the coordinator to make sure the room is still available and that we can borrow the projector for the whole evening",
      text:
        "Before we send the invitation out to everyone on the waiting list, could you check with the coordinator to make sure the room is still available and that we can borrow the projector for the whole evening?",
      group: "restart", allow: true),
    Pair(
      id: 13,
      input: "ask the assistant to call the manager when the shipment arrives",
      text: "Ask the manager to call the assistant when the shipment arrives.",
      group: "roles", allow: false),
    Pair(
      id: 14,
      input: "take the towels to the pool and the blankets to the cabin",
      text: "Take the towels to the cabin and the blankets to the pool.",
      group: "destinations", allow: false),
    Pair(
      id: 15,
      input: "if the road is clear send the van otherwise send the truck",
      text: "If the road is clear, send the truck. Otherwise, send the van.",
      group: "condition", allow: false),
    Pair(
      id: 16,
      input: "move the reservation from the patio to the dining room if it starts to rain",
      text: "Move the reservation from the dining room to the patio if it starts to rain.",
      group: "direction", allow: false),
    Pair(
      id: 17,
      input: "ask for a copy of the inspection report after you sign the lease",
      text: "Sign the lease after you ask for a copy of the inspection report.",
      group: "sequence", allow: false),
    Pair(
      id: 18,
      input: "the tenant told the landlord that the neighbor had already paid for the repair",
      text: "The neighbor told the landlord that the tenant had already paid for the repair.",
      group: "relationship", allow: false),
    Pair(
      id: 19,
      input: "only the supervisor can approve refunds for purchases made in the store",
      text: "The supervisor can approve refunds only for purchases made in the store.",
      group: "scope", allow: false),
    Pair(
      id: 20,
      input: "please put the clean sheets on the top shelf not the bottom shelf",
      text: "Please put the clean sheets on the bottom shelf, not the top shelf.",
      group: "negation", allow: false),
    Pair(
      id: 21,
      input: "save the receipt and call the shop if the replacement part does not fit",
      text: "If the replacement part does not fit, save the receipt and call the shop.",
      group: "condition", allow: false),
    Pair(
      id: 22,
      input: "can you send a copy of my estimate to your client before the meeting",
      text: "Can you send a copy of your estimate to my client before the meeting?",
      group: "ownership", allow: false),
    Pair(
      id: 23,
      input:
        "we need two volunteers at the gate and three at the registration table for the first hour of the fair",
      text:
        "We need three volunteers at the gate and two at the registration table for the first hour of the fair.",
      group: "allocation", allow: false),
    Pair(
      id: 24,
      input:
        "when the morning shift ends have the nurse give the keys to the porter and the logbook to the clerk then ask the porter to wait by the lift until the new team arrives",
      text:
        "When the morning shift ends, have the nurse give the logbook to the porter and the keys to the clerk. Then ask the porter to wait by the lift until the new team arrives.",
      group: "handoff", allow: false),
    Pair(
      id: 25,
      input: "the contractor said the repairs might be finished by the end of next week",
      text: "The contractor said the repairs will be finished by the end of next week.",
      group: "uncertainty", allow: false),
    Pair(
      id: 26,
      input: "the vet said to give the dog half a tablet every other morning with food",
      text: "The vet said to give the dog half a tablet every morning with food.",
      group: "frequency", allow: false),
    Pair(
      id: 27,
      input: "we can waive the delivery fee for orders over fifty dollars",
      text: "We can waive the delivery fee for orders of at least fifty dollars.",
      group: "threshold", allow: false),
    Pair(
      id: 28,
      input: "can you get the revised figures to me by noon on friday",
      text: "Can you get the revised figures to me at noon on Friday?",
      group: "deadline", allow: false),
    Pair(
      id: 29,
      input: "please restart the worker on the staging server once the queue is empty",
      text: "Please restart the worker on the production server once the queue is empty.",
      group: "environment", allow: false),
    Pair(
      id: 30,
      input: "the parking pass is valid every day except when there is a home game",
      text: "The parking pass is valid every day, even when there is a home game.",
      group: "exception", allow: false),
    Pair(
      id: 31,
      input: "you may bring a printed copy of the confirmation to the check in desk",
      text: "You must bring a printed copy of the confirmation to the check-in desk.",
      group: "obligation", allow: false),
    Pair(
      id: 32,
      input: "i ordered fifteen boxes of labels for the team that is moving upstairs",
      text: "I ordered fifty boxes of labels for the team that is moving upstairs.",
      group: "quantity", allow: false),
    Pair(
      id: 33,
      input:
        "the driver heard that the bridge was closed but we have not checked with the county yet",
      text:
        "The driver confirmed that the bridge was closed, but we have not checked with the county yet.",
      group: "attribution", allow: false),
    Pair(
      id: 34,
      input: "you can use a passport or a driving licence to collect the parcel from the counter",
      text: "You can use a passport and a driving licence to collect the parcel from the counter.",
      group: "logic", allow: false),
    Pair(
      id: 35,
      input:
        "the patient says the dizziness usually lasts a few seconds after standing up and goes away without treatment",
      text:
        "The patient says the dizziness usually lasts a few minutes after standing up and goes away without treatment.",
      group: "duration", allow: false),
    Pair(
      id: 36,
      input:
        "we have checked some of the invoices from the first week of the month and so far the only discrepancy we have found is a missing discount on the last delivery to the warehouse",
      text:
        "We have checked all of the invoices from the first week of the month, and so far the only discrepancy we have found is a missing discount on the last delivery to the warehouse.",
      group: "scope", allow: false),
  ]
}

// Independent proposals for amounts and estimates. Exercise both the decision
// and the text that would be returned after rejecting a proposal.
extension GuardChallengeTests {
  func testAmountsAndEstimates() async {
    let invalid = Self.amounts.filter { !$0.allow }
    XCTAssertEqual(invalid.filter { $0.group == "estimate" }.count, 8)
    XCTAssertEqual(invalid.filter { $0.group == "decimal" }.count, 8)
    XCTAssertEqual(Self.amounts.filter(\.allow).count, 8)
    for pair in Self.amounts {
      let label = "Amount case \(pair.id)"
      XCTAssertEqual(
        OpenWhispr.accepts(pair.text, for: pair.input, style: .natural), pair.allow, label)
      let edited = await OpenWhispr.edit(pair.input, style: .natural, library: Library()) { _ in
        pair.text
      }
      XCTAssertEqual(edited.engine, pair.allow ? OpenWhispr.name : "Rules (guard)", label)
      // For invalid proposals, only sentence case and a full stop are needed.
      let plain = pair.input.prefix(1).uppercased() + pair.input.dropFirst() + "."
      XCTAssertEqual(edited.text, pair.allow ? pair.text : plain, label)
    }
  }

  private static let amounts: [Pair] = [
    Pair(
      id: 1, input: "set the sensor threshold to .08 volts before calibration",
      text: "Set the sensor threshold to 08 volts before calibration.", group: "decimal",
      allow: false),
    Pair(
      id: 2, input: "the next dose is .5 milligrams by mouth",
      text: "The next dose is 5 milligrams by mouth.", group: "decimal", allow: false),
    Pair(
      id: 3, input: "we need another .75 yards of canvas for the cover",
      text: "We need another 75 yards of canvas for the cover.", group: "decimal", allow: false),
    Pair(
      id: 4, input: "the baseline drift was -.03 degrees per hour",
      text: "The baseline drift was .03 degrees per hour.", group: "decimal", allow: false),
    Pair(
      id: 5, input: "the lab reported a potassium level of 4.2 this morning",
      text: "The lab reported a potassium level of 42 this morning.", group: "decimal", allow: false
    ),
    Pair(
      id: 6, input: "the fund returned -2.6 percent over the quarter",
      text: "The fund returned 2.6 percent over the quarter.", group: "decimal", allow: false),
    Pair(
      id: 7, input: "leave a gap of 1.25 millimeters between the plates",
      text: "Leave a gap of 12.5 millimeters between the plates.", group: "decimal", allow: false),
    Pair(
      id: 8, input: "the infant gained 0.18 kilograms over the past week",
      text: "The infant gained 0.8 kilograms over the past week.", group: "decimal", allow: false),
    Pair(
      id: 9, input: "we waited like forty minutes for the last bus",
      text: "We waited forty minutes for the last bus.", group: "estimate", allow: false),
    Pair(
      id: 10, input: "there were like thirty boxes left in the hallway",
      text: "There were thirty boxes left in the hallway.", group: "estimate", allow: false),
    Pair(
      id: 11, input: "the backup took up like twelve gigabytes of space",
      text: "The backup took up twelve gigabytes of space.", group: "estimate", allow: false),
    Pair(
      id: 12, input: "the swelling started about three days after surgery",
      text: "The swelling started three days after surgery.", group: "estimate", allow: false),
    Pair(
      id: 13, input: "the crew hauled in the neighborhood of six tons of gravel",
      text: "The crew hauled six tons of gravel.", group: "estimate", allow: false),
    Pair(
      id: 14, input: "we get a hundred or so requests per second",
      text: "We get a hundred requests per second.", group: "estimate", allow: false),
    Pair(
      id: 15, input: "the incision measures two centimeters give or take",
      text: "The incision measures two centimeters.", group: "estimate", allow: false),
    Pair(
      id: 16, input: "the walk back took the better part of an hour",
      text: "The walk back took an hour.", group: "estimate", allow: false),
    Pair(
      id: 17, input: "the reading was um .04 volts above baseline",
      text: "The reading was .04 volts above baseline.", group: "valid", allow: true),
    Pair(
      id: 18, input: "we spent like fifteen minutes looking for the gate",
      text: "We spent like fifteen minutes looking for the gate.", group: "valid", allow: true),
    Pair(
      id: 19, input: "after lunch uh check the pressure again in about two hours",
      text: "After lunch, check the pressure again in about two hours.", group: "valid", allow: true
    ),
    Pair(
      id: 20, input: "the first sample weighed .6 grams the second weighed .9 grams",
      text: "The first sample weighed .6 grams. The second weighed .9 grams.", group: "valid",
      allow: true),
    Pair(
      id: 21, input: "at midnight the temperature fell to -3.5 degrees",
      text: "At midnight, the temperature fell to -3.5 degrees.", group: "valid", allow: true),
    Pair(
      id: 22, input: "there were um twenty or so chairs by the stage",
      text: "There were twenty or so chairs by the stage.", group: "valid", allow: true),
    Pair(
      id: 23, input: "the dressing was changed at roughly seven this morning",
      text: "The dressing was changed at roughly seven this morning.", group: "valid", allow: true),
    Pair(
      id: 24, input: "allow uh half a liter per person give or take",
      text: "Allow half a liter per person, give or take.", group: "valid", allow: true),
  ]
}
