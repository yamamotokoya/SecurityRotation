import { Controller } from "@hotwired/stimulus"

// 勤務を分けた現場のローテーションの編集(rotation_groups/_shift_form)の、画面の中だけの勤務のタブ。
// - 配置・時間割の画面の勤務のタブ(セッション)とは別物。ここで切り替えてもサーバーには何も送らない
// - 見えていない勤務の欄は隠すだけ(disabled にしない)なので、保存のときは全部の勤務の欄が送られる
// - 開くタブ: URL の #shift-card-勤務ID → サーバーが決めた勤務(openValue。?shift=・直す所のある勤務など) → 最初の勤務
// - 最初の勤務と交代の間隔・回る配置場所が違うタブには「早番と違う」を出す(ローテーション順の違いはサーバーが data-sequence-differs で渡す)
// - JavaScript が動かないときは、タブを出さずに全部の欄が縦に並んだまま
export default class extends Controller {
  static targets = ["tablist", "tab", "panel", "openField"]
  static values = { open: Number }

  connect() {
    if (this.tabTargets.length < 2) return

    this.tablistTarget.hidden = false
    this.element.classList.add("is-shift-tabbed")
    this.panelTargets.forEach((panel) => {
      panel.setAttribute("role", "tabpanel")
      panel.setAttribute("aria-labelledby", `shift-tab-${panel.dataset.shiftId}`)
    })
    this.show(this.initialId())
    this.refresh()
  }

  initialId() {
    const match = window.location.hash.match(/^#shift-card-(\d+)$/)
    const ids = this.tabTargets.map((tab) => tab.dataset.shiftId)
    if (match && ids.includes(match[1])) return match[1]
    if (this.hasOpenValue && ids.includes(String(this.openValue))) return String(this.openValue)
    return ids[0]
  }

  select(event) {
    this.show(event.currentTarget.dataset.shiftId)
  }

  // ←→・Home・End でタブを移る(押したタブを開く)
  keydown(event) {
    const tabs = this.tabTargets
    const index = tabs.indexOf(event.currentTarget)
    let next = null
    if (event.key === "ArrowRight" || event.key === "ArrowDown") next = tabs[(index + 1) % tabs.length]
    else if (event.key === "ArrowLeft" || event.key === "ArrowUp") next = tabs[(index - 1 + tabs.length) % tabs.length]
    else if (event.key === "Home") next = tabs[0]
    else if (event.key === "End") next = tabs[tabs.length - 1]
    if (!next) return

    event.preventDefault()
    this.show(next.dataset.shiftId)
    next.focus()
  }

  show(id) {
    this.tabTargets.forEach((tab) => {
      const current = tab.dataset.shiftId === id
      tab.setAttribute("aria-selected", current ? "true" : "false")
      tab.tabIndex = current ? 0 : -1
      tab.classList.toggle("is-current", current)
    })
    this.panelTargets.forEach((panel) => {
      panel.classList.toggle("is-tab-hidden", panel.dataset.shiftId !== id)
    })
    if (this.hasOpenFieldTarget) this.openFieldTarget.value = id
  }

  // 入力のきまり(交代の間隔が空など)に引っかかった欄が隠れたタブにあれば、そのタブを開く(開かないとブラウザが知らせを出せない)
  showInvalid(event) {
    if (!this.element.classList.contains("is-shift-tabbed")) return

    const panel = event.target.closest("[data-shift-tabs-target~='panel']")
    if (panel && panel.classList.contains("is-tab-hidden")) this.show(panel.dataset.shiftId)
  }

  // 「早番と違う」の印を、今の入力で見直す
  refresh() {
    if (this.panelTargets.length < 2) return

    const first = this.valuesOf(this.panelTargets[0])
    this.panelTargets.slice(1).forEach((panel) => {
      const values = this.valuesOf(panel)
      const differs = values.slot !== first.slot || values.posts !== first.posts || panel.dataset.sequenceDiffers === "1"
      const tab = this.tabTargets.find((t) => t.dataset.shiftId === panel.dataset.shiftId)
      const mark = tab?.querySelector(".shift-edit-tab-mark")
      if (mark) mark.hidden = !differs
    })
  }

  valuesOf(panel) {
    const id = panel.dataset.shiftId
    const slot = panel.querySelector(`input[name="shifts[${id}][slot_duration_minutes]"]`)?.value.trim() ?? ""
    const posts = Array.from(panel.querySelectorAll(`input[type="checkbox"][name="shifts[${id}][post_ids][]"]:checked:not(:disabled)`))
      .map((input) => input.value).sort().join(",")
    return { slot, posts }
  }
}
