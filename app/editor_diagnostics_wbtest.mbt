///|
/// P1-4 回填回归：真编译诊断按路径后缀对齐工程文件；脏草稿不标注。
fn file_diagnostic_lines_case(
  diagnostics : Array[@export.CompileDiagnostic],
  resource : String,
  dirty : Bool,
) -> Array[Int32] {
  let model = {
    ..initial_model(),
    compile_report: Some({
      ok: false,
      exit_code: 1,
      target: "native",
      source_path: "",
      output: "",
      diagnostics,
      artifacts: [],
      work_root: "/tmp/proj",
    }),
  }
  file_diagnostic_lines(model, resource, dirty)
}

///|
test "compile diagnostics map by path suffix" {
  let lines = file_diagnostic_lines_case(
    [
      {
        severity: "error",
        code: "4014",
        file: "/tmp/proj/app/handlers.mbt",
        line: 12,
        column: 3,
        text: "type mismatch",
      },
      {
        severity: "warning",
        code: "",
        file: "/tmp/proj/README.md",
        line: 2,
        column: 1,
        text: "unused",
      },
      {
        severity: "error",
        code: "",
        file: " elsewhere.mbt",
        line: 0,
        column: 0,
        text: "unknown line",
      },
    ],
    "app/handlers.mbt",
    false,
  )
  // 只有本文件的诊断命中；行 0（未知行）不标
  assert_eq(lines, [12])
  // 反向后缀也对齐（报告给相对路径、资源是工程相对——等价形态）
  let relative = file_diagnostic_lines_case(
    [
      {
        severity: "error",
        code: "",
        file: "app/handlers.mbt",
        line: 3,
        column: 1,
        text: "x",
      },
    ],
    "app/handlers.mbt",
    false,
  )
  assert_eq(relative, [3])
  // 别的文件不命中
  let other = file_diagnostic_lines_case(
    [
      {
        severity: "error",
        code: "",
        file: "/tmp/proj/lib/util.mbt",
        line: 7,
        column: 1,
        text: "y",
      },
    ],
    "app/handlers.mbt",
    false,
  )
  assert_eq(other, [])
  // 脏草稿不标注（诊断对应上一次编译的文本）
  let dirty = file_diagnostic_lines_case(
    [
      {
        severity: "error",
        code: "",
        file: "/tmp/proj/app/handlers.mbt",
        line: 12,
        column: 3,
        text: "type mismatch",
      },
    ],
    "app/handlers.mbt",
    true,
  )
  assert_eq(dirty, [])
}
