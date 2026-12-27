import XCTest

@testable import FlowCore

final class ParagraphTests: XCTestCase {
  private let context =
    "The community garden had more visitors this spring than in any previous year. The committee has arranged for a second gate at the far end of the path to help with the queues."

  func testExplicitTopicChangesAndFollowUpDirections() {
    for next in [
      "Regarding the summer program, all the instructors have confirmed their dates and submitted their lesson plans.",
      "And then, regarding the annual accounts, the board will review the figures at the meeting on Monday.",
      "Moving on to the playground, the new slide has already arrived at the warehouse.",
      "The second issue is how to pay for the repairs to the roof of the shed.",
      "And lastly, please send the updated schedule to the parents who signed up for the workshop.",
      "Then we need to decide where to store the spare tools for next year.",
      "I want the designers to bring a new set of drawings to the next meeting.",
    ] {
      let result = Clean.paragraphs(context + " " + next)
      XCTAssertEqual(result, context + "\n\n" + next)
      XCTAssertEqual(Clean.paragraphs(result), result)
    }
  }

  func testKeepRelatedQuestionsTogether() {
    for question in [
      "Do we have a date for the new gate to open?",
      "What's the estimate for putting up signs at both entrances?",
      "What are the plans for the next open day?",
      "How much will the second gate cost to install?",
    ] {
      let questions =
        question
        + " Could someone check with the committee this afternoon and report back to us? Can we get an answer by Friday?"
      XCTAssertEqual(Clean.paragraphs(context + " " + questions), context + "\n\n" + questions)
    }
  }

  func testContrastAboutTheSameRequestStaysTogether() {
    for (negative, positive) in [
      (
        "We don't want it just for club members.",
        "We want it to be open to every interested visitor."
      ),
      ("I do not need a map.", "I need you to send me the train schedule for the weekend."),
      ("I don’t want the whole list.", "Instead, I want to see which areas are ready to use."),
    ] {
      let raw = context + " " + negative + " " + positive
      XCTAssertEqual(Clean.paragraphs(raw), raw)
    }
    let unrelated = context + " We don't want it just for members. The decision is final."
    let next = "We want to set up a workshop with the school as well."
    XCTAssertEqual(Clean.paragraphs(unrelated + " " + next), unrelated + "\n\n" + next)
  }

  func testPreservesExistingStructureAndContinuations() {
    let transition =
      "Regarding the new schedule, the volunteers will meet next week to agree on the changes."
    let long =
      context + " " + context
      + " Many families have asked whether the work could begin early in the spring."
    let examples: [String] = [
      context + "\n" + transition,
      "1. " + context + " 2. " + transition,
      "git commit -m \"" + context + " " + transition + "\"",
      context + " Moving on to a larger plot was a difficult decision for the family to make.",
      context + " If that fails, we will have to try another way to control the queues.",
      context + " If the funding comes through. Then we need to order the gate by the end of June.",
      long + " If so, we can get the new gate in place by the end of June.",
      context + " What we need most is a group of volunteers to help us open the gate.",
      context + " Regarding this.",
    ]
    for text in examples {
      XCTAssertEqual(Clean.paragraphs(text), text)
    }
  }
}
