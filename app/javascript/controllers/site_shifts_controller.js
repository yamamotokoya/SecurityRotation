import { Controller } from "@hotwired/stimulus"

// 勤務を分ける(早番・遅番など。SiteShift の先頭)の入力欄。
// 現場の登録・会社の設定の現場の行・勤務の編集の3つの画面で使う。
// - mode "guide": 始業・終業が9時間(guideMinutes)を超えたら、その場で「勤務を分けますか？」を出す。
//   超えていなければ隠し、中の欄は送らない(勤務には触らない)
// - mode "edit": いつも出す(勤務の編集の画面)
// 「分ける」を選ぶと、勤務が無ければ始業〜終業を半分に分けた2行を作る。時刻・名前・数(max まで)は自由に変えられる。
// 名前は時刻から付けた見本を出す(正しい名前は保存のときにサーバーが付ける。SiteShift.name_for と同じ決まり)。
// 名前を触った行は auto_name を "0" にし、空に戻すと自動("1")に戻す。
// 使用中の現場を分けるとき(impact)・分けた現場を戻すとき(wasSplit)は、送る前の確認の文をフォームに付ける
export default class extends Controller {
  static targets = ["guide", "hoursText", "editor", "list", "template", "row", "bar", "addButton", "confirm",
                    "siteStart", "siteEnd", "choice", "note"]
  static values = {
    mode: { type: String, default: "guide" },
    max: { type: Number, default: 4 },
    guideMinutes: { type: Number, default: 540 },
    start: String,
    end: String,
    wasSplit: Boolean,
    impactDays: { type: Number, default: 0 },
    impactSlots: { type: Number, default: 0 }
  }

  connect() {
    this.touched = this.rowTargets.length > 0
    this.index = this.rowTargets.length
    this.update()
  }

  // 始業・終業を変えたとき
  hoursChanged() {
    if (!this.touched && this.splitChosen()) this.halve()
    this.update()
  }

  // 「分けない」「分ける」を選んだとき
  choose() {
    if (this.splitChosen() && this.visibleRows().length === 0) this.halve()
    this.update()
  }

  add() {
    const rows = this.visibleRows()
    if (rows.length >= this.maxValue) return
    const last = rows[rows.length - 1]
    const from = last ? toMinutes(last.querySelector("[data-role=end]").value) : toMinutes(this.siteStart())
    this.appendRow(from, from + 8 * 60)
    this.touched = true
    this.update()
  }

  remove(event) {
    const row = event.target.closest("[data-site-shifts-target=row]")
    if (!row || this.visibleRows().length <= 2) return
    const id = row.querySelector("[data-role=id]")
    if (id && id.value) {
      row.querySelector("[data-role=destroy]").value = "1"
      row.hidden = true
    } else {
      row.remove()
    }
    this.touched = true
    this.update()
  }

  // 名前を触ったら自動をやめる。空にしたら自動に戻す
  rename(event) {
    const row = event.target.closest("[data-site-shifts-target=row]")
    row.querySelector("[data-role=auto]").value = event.target.value.trim() === "" ? "1" : "0"
    this.touched = true
    this.update()
  }

  timeChanged() {
    this.touched = true
    this.update()
  }

  // ---- 中で使う ----

  update() {
    const minutes = spanMinutes(this.siteStart(), this.siteEnd())
    const long = minutes > this.guideMinutesValue
    const shown = this.modeValue === "edit" || long
    if (this.hasHoursTextTarget) {
      this.hoursTextTarget.hidden = !long
      this.hoursTextTarget.textContent = `始業から終業まで${hoursLabel(minutes)}あります。`
    }
    if (this.hasGuideTarget) this.guideTarget.hidden = !shown
    const split = shown && this.splitChosen()
    if (this.hasEditorTarget) this.editorTarget.hidden = !split

    // 見えていない欄は送らない(勤務に触らない)
    this.choiceTargets.forEach((input) => { input.disabled = !shown })
    this.rowTargets.forEach((row) => {
      row.querySelectorAll("input").forEach((input) => { input.disabled = !split })
    })

    this.fillNames()
    this.drawBar()
    const count = this.visibleRows().length
    if (this.hasAddButtonTarget) this.addButtonTarget.hidden = count >= this.maxValue
    this.rowTargets.forEach((row) => {
      const button = row.querySelector("[data-role=remove]")
      if (button) button.hidden = count <= 2
    })
    this.updateConfirm(shown)
  }

  splitChosen() {
    const checked = this.choiceTargets.find((input) => input.checked)
    return checked ? checked.value === "1" : false
  }

  unsplitChosen() {
    const checked = this.choiceTargets.find((input) => input.checked)
    return checked ? checked.value === "0" : false
  }

  siteStart() { return this.hasSiteStartTarget ? this.siteStartTarget.value : this.startValue }
  siteEnd() { return this.hasSiteEndTarget ? this.siteEndTarget.value : this.endValue }

  visibleRows() { return this.rowTargets.filter((row) => !row.hidden) }

  // 始業〜終業を半分に分けた2行にする(30分単位にそろえる)
  halve() {
    this.rowTargets.forEach((row) => {
      const id = row.querySelector("[data-role=id]")
      if (id && id.value) {
        row.querySelector("[data-role=destroy]").value = "1"
        row.hidden = true
      } else {
        row.remove()
      }
    })
    const from = toMinutes(this.siteStart())
    const span = spanMinutes(this.siteStart(), this.siteEnd())
    const middle = from + Math.round(span / 2 / 30) * 30
    this.appendRow(from, middle)
    this.appendRow(middle, from + span)
  }

  appendRow(from, to) {
    const html = this.templateTarget.innerHTML.replaceAll("__INDEX__", `n${this.index++}`)
    this.listTarget.insertAdjacentHTML("beforeend", html)
    const row = this.listTarget.lastElementChild
    row.querySelector("[data-role=start]").value = toClock(from)
    row.querySelector("[data-role=end]").value = toClock(to)
  }

  // 自動の行に、時刻から付けた名前の見本を入れる(SiteShift.name_for と同じ決まり)
  fillNames() {
    const shifts = this.visibleRows().map((row, position) => ({ row, position, ...windowOf(row) }))
      .filter((shift) => shift.from !== null)
    const names = nameFor(shifts)
    shifts.forEach((shift) => {
      const input = shift.row.querySelector("[data-role=name]")
      const auto = shift.row.querySelector("[data-role=auto]").value !== "0"
      if (auto) input.value = names.get(shift) || ""
      const remove = shift.row.querySelector("[data-role=remove]")
      if (remove) remove.setAttribute("aria-label", `${input.value || "この勤務"}を削除`)
    })
  }

  // 1日の帯。勤務ごとに1段ずつ、始業から終業までのどこにあるかを描く(重なる所が引き継ぎ)
  drawBar() {
    if (!this.hasBarTarget) return
    const shifts = this.visibleRows().map((row) => ({ row, ...windowOf(row) })).filter((shift) => shift.from !== null)
    this.barTarget.replaceChildren()
    if (shifts.length === 0) return
    const from = Math.min(...shifts.map((shift) => shift.from))
    const to = Math.max(...shifts.map((shift) => shift.to))
    const span = Math.max(to - from, 1)
    // 1時間ごとのマス目(時間割のマス目と同じ見え方)
    this.barTarget.style.setProperty("--shift-hour", `${(60 / span) * 100}%`)
    shifts.forEach((shift) => {
      const lane = document.createElement("div")
      lane.className = "shift-bar-lane"
      const block = document.createElement("span")
      block.className = "shift-bar-block"
      block.style.left = `${((shift.from - from) / span) * 100}%`
      block.style.width = `${((shift.to - shift.from) / span) * 100}%`
      block.textContent = shift.row.querySelector("[data-role=name]").value
      lane.appendChild(block)
      this.barTarget.appendChild(lane)
    })
    const scale = document.createElement("div")
    scale.className = "shift-bar-scale"
    const left = document.createElement("span")
    left.textContent = clockLabel(from)
    const right = document.createElement("span")
    right.textContent = clockLabel(to)
    scale.append(left, right)
    this.barTarget.appendChild(scale)
  }

  // 送る前の確認の文。使用中の現場を分けるとき・分けた現場を戻すときだけ
  updateConfirm(shown) {
    const form = this.element.closest("form") || this.element.querySelector("form")
    if (!form) return
    let message = null
    if (shown && this.splitChosen() && !this.wasSplitValue && this.impactSlotsValue > 0) {
      message = `勤務を分けると、これからの時間割（${this.impactDaysValue}日分）は消えます。` +
        "出勤はそのまま残ります。分けたあと、勤務ごとに時間割を作り直します。よろしいですか？"
    } else if (shown && this.unsplitChosen() && this.wasSplitValue) {
      message = "勤務を分けない形に戻します。勤務ごとの時間割は記録に残して消え、出勤は勤務の区別なしで残ります。よろしいですか？"
    }
    if (message) form.dataset.turboConfirm = message
    else delete form.dataset.turboConfirm
    if (this.hasConfirmTarget) {
      this.confirmTarget.value = message && this.splitChosen() ? "1" : "0"
      this.confirmTarget.disabled = !message
    }
  }
}

const DAY = 24 * 60
const DAY_NAMES = { 0: [], 1: ["日勤"], 2: ["早番", "遅番"], 3: ["早番", "中番", "遅番"], 4: ["早番", "中番1", "中番2", "遅番"] }

function toMinutes(clock) {
  const match = /^(\d{1,2}):(\d{2})/.exec(clock || "")
  return match ? Number(match[1]) * 60 + Number(match[2]) : null
}

function toClock(minutes) {
  const value = ((minutes % DAY) + DAY) % DAY
  return `${String(Math.floor(value / 60)).padStart(2, "0")}:${String(value % 60).padStart(2, "0")}`
}

function clockLabel(minutes) {
  return minutes >= DAY ? `翌${toClock(minutes)}` : toClock(minutes)
}

// 始業から終業までの分。終わりが始まり以前なら次の日(同じ時刻は24時間)
function spanMinutes(start, end) {
  const from = toMinutes(start)
  let to = toMinutes(end)
  if (from === null || to === null) return 0
  if (to <= from) to += DAY
  return to - from
}

function hoursLabel(minutes) {
  const hours = Math.floor(minutes / 60)
  const rest = minutes % 60
  return rest === 0 ? `${hours}時間` : `${hours}時間${rest}分`
}

function windowOf(row) {
  const from = toMinutes(row.querySelector("[data-role=start]").value)
  const end = toMinutes(row.querySelector("[data-role=end]").value)
  if (from === null || end === null) return { from: null, to: null }
  return { from, to: end <= from ? end + DAY : end }
}

function nameFor(shifts) {
  const isFull = (shift) => shift.to - shift.from === DAY
  const crosses = (shift) => shift.to > DAY || isFull(shift)
  const dayShifts = shifts.filter((shift) => !crosses(shift)).sort((a, b) => a.from - b.from || a.to - b.to)
  const dayNames = DAY_NAMES[dayShifts.length] || DAY_NAMES[4]
  const names = new Map()
  shifts.forEach((shift) => {
    let name
    if (isFull(shift)) name = "当務"
    else if (crosses(shift)) name = "夜勤"
    else {
      const index = dayShifts.indexOf(shift)
      name = dayNames[index] || `勤務${index + 1}`
    }
    names.set(shift, name)
  })
  const counts = {}
  names.forEach((name) => { counts[name] = (counts[name] || 0) + 1 })
  const seen = {}
  ;[...shifts].sort((a, b) => a.from - b.from || a.position - b.position).forEach((shift) => {
    const name = names.get(shift)
    if (counts[name] < 2) return
    seen[name] = (seen[name] || 0) + 1
    names.set(shift, `${name}${seen[name]}`)
  })
  return names
}
