///|
/// 工作区全文搜索（G4 F3）：对扫描树里的文本文件逐个 read_text 找子串。
/// 任务形态与 walk 同款（@services.ServiceTask + 完成回调状态机）;上限
/// 双护栏（文件数/命中数）+ 每文件命中数上限,大仓库不失控。

///|
/// 一条命中:文件 rel + 1-based 行号 + 截断摘录。
pub(all) struct SearchHit {
  rel : String
  line : Int32
  preview : String
}

///|
const SEARCH_MAX_FILES : Int32 = 60

///|
const SEARCH_MAX_HITS : Int32 = 200

///|
const SEARCH_MAX_PER_FILE : Int32 = 8

///|
/// 摘录宽度:命中行首尾裁到 ~96 字符（中文按字符算,够读即可）。
fn search_preview(line : String) -> String {
  let trimmed = line.trim(chars=" \t").to_owned()
  if trimmed.length() <= 96 {
    return trimmed
  }
  let buf = StringBuilder()
  let mut taken = 0
  for ch in trimmed {
    if taken >= 96 {
      break
    }
    buf.write_char(ch)
    taken = taken + 1
  }
  buf.to_string() + "…"
}

///|
priv struct SearchState {
  files : @services.FileServices
  root : String
  query : String
  queue : Array[String]
  hits : Array[SearchHit]
  /// 已完整读过的文件数（上限护栏）
  mut scanned : Int32
  options : SearchOptions
}

///|
/// 搜索任务:完成后 `Success(Array[SearchHit])`;基础设施失败走
/// `Failure`（单文件读失败跳过,不算失败——搜索要容忍个别文件读不到）。
pub fn project_search_task(
  files : @services.FileServices,
  root : String,
  targets : Array[String],
  query~ : String,
  options~ : SearchOptions = {
    match_case: false,
    use_regex: false,
    whole_word: false,
  },
) -> @services.ServiceTask[Array[SearchHit]] {
  @services.ServiceTask::new(
    key="project:search:\{root}:\{query}",
    label="搜索 \{query}",
    start=complete => {
      let state : SearchState = SearchState::{
        files,
        root,
        query,
        queue: targets,
        hits: [],
        scanned: 0,
        options,
      }
      search_step(state, complete)
      None
    },
  )
}

///|
fn search_step(
  state : SearchState,
  complete : (@services.ServiceTaskResult[Array[SearchHit]]) -> Unit,
) -> Unit {
  // 护栏:文件数/命中数任一到顶即收
  if state.scanned >= SEARCH_MAX_FILES || state.hits.length() >= SEARCH_MAX_HITS {
    complete(Success(state.hits))
    return
  }
  let rel = match state.queue.pop() {
    Some(head) => head
    None => {
      complete(Success(state.hits))
      return
    }
  }
  state.scanned = state.scanned + 1
  let _ = (state.files.read_text_fn)("\{state.root}/\{rel}").start(result => {
    match result {
      Success(text) => {
        // 逐行找子串;单文件命中数到顶就跳到下一文件
        let mut line_no = 0
        let mut file_hits = 0
        for view in text.split("\n") {
          let line = view.to_owned()
          line_no = line_no + 1
          if file_hits >= SEARCH_MAX_PER_FILE ||
            state.hits.length() >= SEARCH_MAX_HITS {
            break
          }
          if search_line_spans(line, state.query, state.options).length() > 0 {
            state.hits.push(SearchHit::{
              rel,
              line: line_no,
              preview: search_preview(line),
            })
            file_hits = file_hits + 1
          }
        }
        search_step(state, complete)
      }
      // 单文件读失败 = 跳过继续（搜索的韧性口径）
      Failure(_) => search_step(state, complete)
      Cancelled => complete(Cancelled)
    }
  })
}

///|
/// 全部替换的回执：写回了哪些文件（各替换几处）+ 因已打开而跳过的文件。
pub(all) struct SearchReplaceOutcome {
  replaced_files : Array[String]
  replaced_count : Int32
  skipped : Array[String]
}

///|
priv struct ReplaceState {
  files : @services.FileServices
  root : String
  query : String
  replacement : String
  options : SearchOptions
  queue : Array[String]
  replaced_files : Array[String]
  mut replaced_count : Int32
  skipped : Array[String]
  /// 已完整读过的文件数（上限护栏，与搜索同量级）
  mut scanned : Int32
}

///|
/// 全部替换（H6）：读文件 → 按选项替换 → 有变化才写回。
/// `skip_rel` 里的文件**只读不写**（已打开的文档：缓冲区是真源，
/// 直接写盘会被下次保存覆盖——用户会被静默丢改动，绝对不行）。
pub fn project_replace_task(
  files : @services.FileServices,
  root : String,
  targets : Array[String],
  query~ : String,
  replacement~ : String,
  options~ : SearchOptions,
  skip_rel~ : Array[String] = [],
) -> @services.ServiceTask[SearchReplaceOutcome] {
  @services.ServiceTask::new(
    key="project:replace:\\{root}:\\{query}:\\{replacement}",
    label="替换 \\{query}",
    start=complete => {
      let state : ReplaceState = ReplaceState::{
        files,
        root,
        query,
        replacement,
        options,
        queue: targets,
        replaced_files: [],
        replaced_count: 0,
        skipped: [],
        scanned: 0,
      }
      ignore(skip_rel)
      replace_step(state, skip_rel, complete)
      None
    },
  )
}

///|
fn replace_step(
  state : ReplaceState,
  skip_rel : Array[String],
  complete : (@services.ServiceTaskResult[SearchReplaceOutcome]) -> Unit,
) -> Unit {
  if state.scanned >= SEARCH_MAX_FILES {
    complete(Success(replace_outcome_of(state)))
    return
  }
  let rel = match state.queue.pop() {
    Some(head) => head
    None => {
      complete(Success(replace_outcome_of(state)))
      return
    }
  }
  state.scanned = state.scanned + 1
  replace_one(state, rel, skip_rel, complete)
}

///|
fn replace_outcome_of(state : ReplaceState) -> SearchReplaceOutcome {
  SearchReplaceOutcome::{
    replaced_files: state.replaced_files,
    replaced_count: state.replaced_count,
    skipped: state.skipped,
  }
}

///|
fn array_remove_string(list : Array[String], value : String) -> Unit {
  let mut found = -1
  for i, item in list {
    if item == value {
      found = i
      break
    }
  }
  if found >= 0 {
    let _ = list.remove(found)
  }
}

///|
/// 单文件的读→换→写链；任何出口都汇入 `replace_step` 继续。
fn replace_one(
  state : ReplaceState,
  rel : String,
  skip_rel : Array[String],
  complete : (@services.ServiceTaskResult[SearchReplaceOutcome]) -> Unit,
) -> Unit {
  let skip = skip_rel.contains(rel)
  let _ = (state.files.read_text_fn)("\{state.root}/\{rel}").start(result => {
    match result {
      Success(text) => {
        let new_text = search_replace_multiline(
          text,
          state.query,
          state.replacement,
          state.options,
        )
        if new_text == text {
          replace_step(state, skip_rel, complete)
          return
        }
        if skip {
          // 已打开的文档只读不写（缓冲区是真源——见外层注释）
          state.skipped.push(rel)
          replace_step(state, skip_rel, complete)
          return
        }
        let count = search_count_occurrences(text, state.query, state.options)
        state.replaced_count = state.replaced_count + count
        state.replaced_files.push(rel)
        let _ = (state.files.write_text_fn)("\{state.root}/\{rel}", new_text).start(wrote => {
            match wrote {
              Success(_) => ()
              Failure(_) =>
                // 写失败如实回扣（不静默丢改动也不虚报）
                state.replaced_count = state.replaced_count - count
              Cancelled => {
                state.replaced_count = state.replaced_count - count
                array_remove_string(state.replaced_files, rel)
                complete(Cancelled)
                return
              }
            }
            array_remove_string(state.replaced_files, rel)
            state.skipped.push(rel)
            replace_step(state, skip_rel, complete)
          },
        )
      }
      // 单文件读失败 = 跳过继续（搜索的韧性口径）
      Failure(_) => replace_step(state, skip_rel, complete)
      Cancelled => complete(Cancelled)
    }
  })
}

///|
/// 多行替换：按行替换后重组（保留原有换行结构；末行无换行也正确）。
fn search_replace_multiline(
  text : String,
  query : String,
  replacement : String,
  options : SearchOptions,
) -> String {
  let lines = text.split("\n")
  let out : Array[String] = []
  for view in lines {
    out.push(search_replace_line(view.to_owned(), query, replacement, options))
  }
  join_search_lines(out, text.has_suffix("\\n"))
}

///|
fn join_search_lines(lines : Array[String], trailing_newline : Bool) -> String {
  let buf = StringBuilder()
  let mut index = 0
  for line in lines {
    if index > 0 {
      buf.write_char('\n')
    }
    buf.write_string(line)
    index = index + 1
  }
  if trailing_newline {
    buf.write_char('\n')
  }
  buf.to_string()
}

///|
/// 替换处数统计（写回前先数，写失败回扣用）。
fn search_count_occurrences(
  text : String,
  query : String,
  options : SearchOptions,
) -> Int32 {
  let mut total = 0
  for view in text.split("\\n") {
    total = total + search_line_spans(view.to_owned(), query, options).length()
  }
  total
}
