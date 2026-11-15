-- embterm-open.yazi — EmbTerm（Emacs の中の端末）の中なら、Emacs にファイルを開かせる
--
-- EmbTerm の中では OSC 51;E で Emacs の関数を呼ぶ（embterm.el の
-- `embterm-shell-commands' に載っているものだけ呼べる）。
--   ファイル     -> find-file-other-window
--   ディレクトリ -> dired-other-window
-- EmbTerm の外（WezTerm / iTerm など）では yazi の従来の動作（`open'）に落とす。
--
-- keymap.toml:
--   [[mgr.prepend_keymap]]
--   on = [ "<Enter>" ]
--   run = "plugin embterm-open"
--
-- 引数:
--   --force   mime を見ずに必ず Emacs に送る（Excel / 画像なども）
--
-- 【重要】OSC は io.write で端末へ直接書く。opener や `shell' から起動した
-- 子プロセスには tty が無く（`block = true' を付けない限り）、標準出力も yazi が
-- 吸うので、そちらからでは端末に 1 バイトも届かない（実測）。プラグインの
-- io.write は代替画面のままでも通り、画面も乱れない。
--
-- 【重要】`l' / `<Right>' は yazi の既定のまま（ディレクトリに入る）。Enter を
-- 乗っ取っても yazi の中を歩けるのはこのため。`o' / `O' も従来どおりなので、
-- vim や MarkText で開きたいときはそちらを使う。

-- text/* 以外で Emacs に送る mime（yazi が中身から判定した名前。実測値）
local EMACS_MIMES = {
  ["application/json"] = true,
  ["application/xml"] = true,
  ["application/javascript"] = true,
  ["application/x-sh"] = true,
  ["application/x-shellscript"] = true,
  ["application/toml"] = true,
  ["application/x-yaml"] = true,
  ["inode/x-empty"] = true,
}

local function in_embterm()
  return os.getenv("TERM_PROGRAM") == "EmbTerm"
end

-- Emacs の関数を 1 つ呼ぶ。引数は `split-string-and-unquote' が解くので、
-- バックスラッシュと二重引用符だけ逃がす（空白・日本語はそのまま通る。実測）。
local function call_emacs(fn, path)
  local arg = tostring(path):gsub("\\", "\\\\"):gsub('"', '\\"')
  io.write(string.format('\27]51;E"%s" "%s"\27\\', fn, arg))
  io.flush()
end

-- 選択があればそれを一覧の表示順で、なければ hover 中のものを返す。
-- mime は `cx' を触れる同期側でしか取れないのでここで取っておく。
local get_targets = ya.sync(function()
  local selected, count = {}, 0
  for _, it in pairs(cx.active.selected) do
    -- yazi のバージョンにより File / Url のどちらかが返る（exceldiff.yazi と同じ）
    selected[tostring(it.url or it)] = true
    count = count + 1
  end

  local targets = {}
  if count > 0 then
    for _, f in ipairs(cx.active.current.files) do
      local url = tostring(f.url)
      if selected[url] then
        targets[#targets + 1] = { url = url, is_dir = f.cha.is_dir, mime = f:mime() }
        selected[url] = nil
      end
    end
    -- 別のディレクトリで選択したものは表示順が決まらないので末尾に足す（mime は不明）
    for url in pairs(selected) do
      targets[#targets + 1] = { url = url }
    end
  else
    local hovered = cx.active.current.hovered
    if hovered then
      targets[1] = {
        url = tostring(hovered.url),
        is_dir = hovered.cha.is_dir,
        mime = hovered:mime(),
      }
    end
  end
  return { list = targets, from_selection = count > 0 }
end)

-- Emacs に送る相手か。mime が分からないもの（まだ判定されていない・別ディレクトリで
-- 選択したもの）は Emacs に送る。Emacs で開いて困るのは Excel や画像など
-- 「ほかのアプリに割り振ってあるもの」だけで、それらは mime が付いている。
local function for_emacs(target)
  if target.is_dir then
    return true
  end
  local mime = target.mime
  if not mime or mime == "" then
    return true
  end
  return mime:sub(1, 5) == "text/" or EMACS_MIMES[mime] == true
end

return {
  entry = function(_, job)
    local args = (job and job.args) or {}
    local force = args.force == true or args[1] == "--force" or args[1] == "force"

    -- EmbTerm の外では従来どおり（`open' はディレクトリなら入る）
    if not in_embterm() then
      return ya.emit("open", {})
    end

    local targets = get_targets()
    if #targets.list == 0 then
      return
    end

    -- hover 中の 1 件だけのときは mime で振り分け、Emacs 向きでなければ yazi に任せる。
    -- 明示的に選択したものは「そう指示した」と見て、まとめて Emacs に送る。
    if not targets.from_selection and not force and not for_emacs(targets.list[1]) then
      return ya.emit("open", { hovered = true })
    end

    for _, target in ipairs(targets.list) do
      call_emacs(target.is_dir and "dired-other-window" or "find-file-other-window", target.url)
    end
  end,
}
