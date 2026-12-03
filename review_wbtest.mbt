///|
test "manual decisions replay with optimistic revisions and preserve old decisions" {
  let (template, image) = test_sheet()
  let scan = scan(image, template)
  let sheet = Sheet::new("17", scan)
  assert_eq(sheet.pending(), [1, 4])
  assert_eq(sheet.revision(), 0)
  assert_eq(sheet.outcome(1), MissingReview)
  assert_eq(sheet.outcome(2), NoResponse)
  let part = [3]
  sheet.review(1, Choose(part[:]), "Pencil visible", 0)
  part[0] = 2
  assert_eq(sheet.outcome(1), Responded([3][:]))
  assert_eq(sheet.pending(), [4])
  let stale = try {
    sheet.review(4, Reject, "Another scan", 0)
    false
  } catch {
    ReviewRequired(_) => true
    _ => false
  }
  assert_true(stale)
  assert_eq(sheet.revision(), 1)
  sheet.review(4, Reject, "Two marks", 1)
  assert_eq(sheet.outcome(4), InvalidResponse)
  sheet.reset(1, 2)
  assert_eq(sheet.pending(), [1])
  let restored = replay_journal(scan, parse_json(sheet.journal().stringify()))
  assert_eq(restored.revision(), 3)
  assert_eq(restored.pending(), [1])
  assert_eq(restored.outcome(4), InvalidResponse)
  assert_eq(restored.journal(), sheet.journal())
  assert_true(restored.history()[2].previous is Some(_))
  assert_eq(restored.history()[2].current.map(event => event.note), None)
}

///|
test "invalid or duplicate options leave review state untouched" {
  let (template, image) = test_sheet()
  let item = Sheet::new("sheet", scan(image, template))
  for options in [[], [-1], [4], [1, 1], [0, 1, 2]] {
    let rejected = try {
      item.review(3, Choose(options[:]), "Checked", 0)
      false
    } catch {
      Invalid(_) => true
      _ => false
    }
    assert_true(rejected)
    assert_eq(item.revision(), 0)
  }
  item.review(3, Choose([2, 0][:]), "Checked", 0)
  assert_eq(item.outcome(3), Responded([0, 2][:]))
}

///|
test "replay refuses tampered previous event and different policy or image" {
  let (template, image) = test_sheet()
  let original = scan(image, template)
  let item = Sheet::new("sheet", original)
  item.review(1, MarkBlank, "A blank by inspection", 0)
  let stored = item.journal()
  let fields = json_object(parse_json(stored.stringify()), "journal")
  let events = json_array(required(fields, "events"), "events")
  let first = json_object(events[0], "event")
  first["previous"] = jint(17)
  let other_image = render_fixture(template, [Ink::solid(0, 0)])
  let policy = DetectionPolicy::new(0.15, 0.45, 90.0, 0.10)
  for
    (scanned, journal) in [
      (original, Json::object(fields)),
      (scan(image, template, policy~), stored),
      (scan(other_image, template), stored),
    ] {
    let rejected = try {
      ignore(replay_journal(scanned, journal))
      false
    } catch {
      Invalid(_) => true
      _ => false
    }
    assert_true(rejected)
  }
}

///|
test "batch duplicates are rejected and removal releases both indexes" {
  let (template, image) = test_sheet()
  let original = scan(image, template)
  let item = Sheet::new("class-a", original)
  let batch = Batch::new(template)
  batch.add(item)
  let duplicate = Sheet::new("class-b", original)
  let rejected = try {
    batch.add(duplicate)
    false
  } catch {
    Invalid(_) => true
    _ => false
  }
  assert_true(rejected)
  assert_eq(batch.ids(), ["class-a"])
  assert_false(batch.remove("nobody"))
  assert_true(batch.remove("class-a"))
  batch.add(duplicate)
  assert_eq(batch.ids(), ["class-b"])
  assert_eq(batch.summary(), {
    sheets: 1,
    answered: 2,
    blank: 1,
    invalid: 0,
    pending: 2,
    manually_reviewed: 0,
  })
}

///|
test "CSV marks unresolved separately and escapes spreadsheet text" {
  let (template, image) = test_sheet()
  let item = Sheet::new(" =1+1", scan(image, template))
  let rejected = try {
    ignore(item.csv())
    false
  } catch {
    ReviewRequired(_) => true
    _ => false
  }
  assert_true(rejected)
  let provisional = item.csv(allow_pending=true)
  assert_true(provisional.contains("\"' =1+1\",2,pending,,automatic,ambiguous"))
  item.review(1, MarkBlank, "Said \"blank\"", 0)
  item.review(4, Reject, "@note", 1)
  let released = item.csv()
  assert_true(
    released.contains(",blank,,manual,ambiguous,\"Said \"\"blank\"\"\""),
  )
  assert_true(released.contains(",invalid,,manual,too_many,\"'@note\""))
}

///|
test "grading blocks unresolved rows and multi-select answers need exact agreement" {
  let (template, image) = test_sheet()
  let item = Sheet::new("grade", scan(image, template))
  let key = AnswerKey::new(template, [[1], [3], [0], [3, 1], [2]], [
    2, 1, 1, 3, 1,
  ])
  let rejected = try {
    ignore(key.grade(item))
    false
  } catch {
    ReviewRequired(_) => true
    _ => false
  }
  assert_true(rejected)
  item.review(1, Choose([3][:]), "Read original", 0)
  item.review(4, Reject, "Two selections", 1)
  let graded = key.grade(item)
  assert_eq(graded.points, 6)
  assert_eq(graded.maximum, 8)
  assert_eq(graded.results[2].kind, Unanswered)
  assert_eq(graded.results[4].kind, Disqualified)
  assert_eq(
    grades_csv([graded]),
    "sheet_id,points,maximum\r\n\"grade\",6,8\r\n",
  )
  let other = AnswerKey::from_json(template, parse_json(key.json().stringify()))
  assert_eq(other.grade(item).json(), graded.json())
  item.review(3, Choose([1][:]), "Amended", 2)
  assert_eq(other.grade(item).results[3].kind, Incorrect)
  assert_eq(other.grade(item).points, 3)
}

///|
test "calibration counts missed marks separately from delegated answers" {
  let (template, image) = test_sheet()
  let initial = scan(image, template)
  let truths = [[1], [3], [], [1, 3], [2]]
  let example = CalibrationCase::new(initial, truths)
  let base = DetectionPolicy::standard()
  let aggressive = DetectionPolicy::new(0.25, 0.50, 90.0, 0.10)
  let reports = calibrate([example], [base, aggressive])
  assert_eq(reports[0].counts, {
    total: 5,
    deferred: 2,
    automatic_errors: 0,
    missed_marks: 0,
    false_marks: 0,
  })
  assert_eq(reports[1].counts, {
    total: 5,
    deferred: 1,
    automatic_errors: 1,
    missed_marks: 1,
    false_marks: 0,
  })
  let sheet = Sheet::new("metrics", initial)
  sheet.review(1, Choose([3][:]), "Read faint mark", 0)
  let score = evaluate(sheet, truths)
  assert_eq(score.auto_questions, 3)
  assert_eq(score.review_questions, 2)
  assert_eq(score.reviewed_correct, 1)
  assert_eq(score.unresolved, 1)
}

///|
test "batch and answer key compare full template identity" {
  let (template, image) = test_sheet()
  let first = Sheet::new("class-b", scan(image, template))
  let other = Template::uniform("Different class", 5, 4, 1)
  let batch = Batch::new(other)
  let key = AnswerKey::new(other, [[0], [1], [2], [3], [0]], [1, 1, 1, 1, 1])
  let rejected = try {
    batch.add(first)
    false
  } catch {
    Invalid(_) => true
    _ => false
  }
  assert_true(rejected)
  assert_true(batch.ids().is_empty())
  let incompatible = try {
    ignore(key.grade(first))
    false
  } catch {
    Invalid(_) => true
    _ => false
  }
  assert_true(incompatible)
  assert_eq(first.pending(), [1, 4])
}
