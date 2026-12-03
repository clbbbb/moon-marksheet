///|
const HELP : String =
  #|MoonMarkSheet
  #|  template TITLE QUESTIONS OPTIONS MAX_MARKS
  #|  print TEMPLATE.json
  #|  print-numbered TEMPLATE.json SERIAL
  #|  scan TEMPLATE.json IMAGE.pgm SHEET_ID
  #|  scan-policy TEMPLATE.json IMAGE.pgm SHEET_ID POLICY.json
  #|  scan-corners TEMPLATE.json IMAGE.pgm SHEET_ID CORNERS.json
  #|  start TEMPLATE.json IMAGE.pgm SHEET_ID
  #|  inspect TEMPLATE.json IMAGE.pgm JOURNAL.json
  #|  review TEMPLATE.json IMAGE.pgm JOURNAL.json REVISION QUESTION ACTION.json NOTE
  #|  reset TEMPLATE.json IMAGE.pgm JOURNAL.json REVISION QUESTION
  #|  crop TEMPLATE.json IMAGE.pgm QUESTION OPTION
  #|  rectify TEMPLATE.json IMAGE.pgm
  #|  export TEMPLATE.json MANIFEST.json [--allow-pending]
  #|  stats TEMPLATE.json MANIFEST.json
  #|  audit TEMPLATE.json MANIFEST.json csv|json
  #|  grade TEMPLATE.json MANIFEST.json KEY.json csv|json
  #|  evaluate TEMPLATE.json IMAGE.pgm JOURNAL.json TRUTH.json
  #|  calibrate TEMPLATE.json CALIBRATION.json POLICIES.json
  #|  fixture TEMPLATE.json MARKS.json normal|skew|shadow
  #|
  #|Commands emit results to standard output and leave inputs unchanged.
  #|Question and option positions on the command line start at 1.
  #|JSON question/option indexes start at 0. Review-required export exits 3.

///|
fn cli_positive(text : String) -> Int32 raise @marks.MarkError {
  let index = read_int(text)
  if index < 1 {
    raise @marks.Invalid("question and option positions start at 1")
  }
  index - 1
}

///|
fn render_cli_fixture(
  template_path : String,
  marks_path : String,
  mode : String,
) -> Unit raise @marks.MarkError {
  let template = read_template(template_path)
  guard read_json(marks_path) is Array(marks) else {
    raise @marks.Invalid("fixture mark list must be a JSON array")
  }
  if marks.length() > 1920 {
    raise @marks.Invalid("fixture mark list has too many entries")
  }
  let ink : Array[@marks.Ink] = []
  for mark in marks {
    guard mark
      is Array([Number(question, ..), Number(option, ..), Number(darkness, ..)]) &&
      question >= 0.0 &&
      question < 60.0 &&
      question == question.floor() &&
      option >= 0.0 &&
      option < 8.0 &&
      option == option.floor() &&
      darkness >= 0.0 &&
      darkness <= 255.0 &&
      darkness == darkness.floor() else {
      raise @marks.Invalid(
        "fixture marks must be [question, option, darkness] integers",
      )
    }
    ink.push({
      question: question.to_int(),
      option: option.to_int(),
      darkness: darkness.to_int(),
      radius: 7,
      dx: 0,
      dy: 0,
    })
  }
  let source = @marks.render_fixture(template, ink)
  let result = match mode {
    "normal" => source
    "skew" | "shadow" => {
      let points : Array[@marks.Point] = [
        { x: 38.0, y: 27.0, },
        { x: 862.0, y: 65.0, },
        { x: 814.0, y: 1217.0, },
        { x: 64.0, y: 1171.0, },
      ]
      @marks.simulate_capture(
        source,
        900,
        1250,
        points,
        if mode == "shadow" {
          90
        } else {
          0
        },
        5,
        44U,
      )
    }
    _ => raise @marks.Invalid("fixture mode must be normal, skew or shadow")
  }
  emit_bytes(result.pgm())
}

///|
fn execute(args : ArrayView[String]) -> Unit raise @marks.MarkError {
  match args {
    [] | ["-h" | "--help"] => println(HELP)
    ["template", title, questions, options, maximum] =>
      println(
        @marks.Template::uniform(
          title,
          read_int(questions),
          read_int(options),
          read_int(maximum),
        )
        .json()
        .stringify(),
      )
    ["print", template] => print(read_template(template).svg())
    ["print-numbered", template, serial] =>
      print(read_template(template).numbered_svg(read_int(serial)))
    ["scan" | "start" as command, template, image, id] => {
      let sheet = @marks.Sheet::new(
        id,
        @marks.scan(read_image(image), read_template(template)),
      )
      let value = if command == "start" {
        sheet.journal()
      } else {
        sheet.json()
      }
      println(value.stringify())
    }
    ["scan-policy", template, image, id, policy_path] => {
      let policy = @marks.DetectionPolicy::from_json(read_json(policy_path))
      let scan = @marks.scan(
        read_image(image),
        read_template(template),
        policy~,
      )
      println(@marks.Sheet::new(id, scan).json().stringify())
    }
    ["scan-corners", template, image, id, file] => {
      let corners = @marks.corners_from_json(read_json(file))
      let scan = @marks.scan_corners(
        read_image(image),
        read_template(template),
        corners,
      )
      println(@marks.Sheet::new(id, scan).json().stringify())
    }
    ["inspect", template, image, journal] =>
      println(
        open_review(read_template(template), image, journal).json().stringify(),
      )
    ["review", template, image, journal, revision, question, action, note] => {
      let sheet = open_review(read_template(template), image, journal)
      sheet.review(
        cli_positive(question),
        @marks.ReviewAction::from_json(read_json(action)),
        note,
        read_int(revision),
      )
      println(sheet.journal().stringify())
    }
    ["reset", template, image, journal, revision, question] => {
      let sheet = open_review(read_template(template), image, journal)
      sheet.reset(cli_positive(question), read_int(revision))
      println(sheet.journal().stringify())
    }
    ["crop", template, path, question, option] => {
      let image = read_image(path)
      let scan = @marks.scan(image, read_template(template))
      emit_bytes(
        scan.crop(image, cli_positive(question), cli_positive(option)).pgm(),
      )
    }
    ["rectify", template, path] => {
      let image = read_image(path)
      let registration = @marks.register(image, read_template(template))
      emit_bytes(registration.rectify(image).pgm())
    }
    ["export", template, manifest] =>
      print(load_batch(read_template(template), manifest).csv())
    ["export", template, manifest, "--allow-pending"] =>
      print(
        load_batch(read_template(template), manifest).csv(allow_pending=true),
      )
    ["stats", template, manifest] =>
      println(
        load_batch(read_template(template), manifest)
        .summary()
        .json()
        .stringify(),
      )
    ["audit", template, manifest, "csv"] =>
      print(load_batch(read_template(template), manifest).audit_csv())
    ["audit", template, manifest, "json"] =>
      println(
        load_batch(read_template(template), manifest).audit_json().stringify(),
      )
    ["grade", template, manifest, key, format] =>
      print_grades(read_template(template), manifest, key, format)
    ["evaluate", template, path, journal, truth] => {
      let sheet = open_review(read_template(template), path, journal)
      let evidence = @marks.evaluate(
        sheet,
        @marks.truth_from_json(read_json(truth)),
      )
      println(evidence.json().stringify())
    }
    ["calibrate", template, manifest, policies] =>
      print_calibration(read_template(template), manifest, policies)
    ["fixture", template, marks, mode] =>
      render_cli_fixture(template, marks, mode)
    _ => raise @marks.Invalid("unknown command or arguments, see --help")
  }
}

///|
fn main {
  execute(@env.args()[2:]) catch {
    @marks.ReviewRequired(message) => output_error(message, 3)
    error => output_error(@marks.error_message(error), 2)
  }
}
