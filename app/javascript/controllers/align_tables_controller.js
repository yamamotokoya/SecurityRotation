import { Controller } from "@hotwired/stimulus"

// 横に並んだ時間割の表(_person_board の、ローテーションごとに分けた表)で、同じ時刻の行の高さと位置をそろえる。
// 配置場所の名前が2行になる表だけ行が高くなり、隣の表と時刻の行がずれて見比べにくいため(2026-12-24 作り手の声)。
// - 同じ段に並んだ表どうしで、表の上の端(「その他の配置」の題の分)・見出しの行・時刻の行を、いちばん高いものに合わせる
// - 時刻の行は、上から同じ時刻が続いている間だけそろえる(始まりや交代の間隔が違う表は、行の時刻そのものが違う)
// - 縦に1つずつ並ぶとき(スマホ)は何もしない
// 「編集する」への切り替え・今のコマの移り変わりで行の高さが変わるので、クラスが変わったらそろえ直す
export default class extends Controller {
  static targets = ["section"]

  connect() {
    this.schedule = this.schedule.bind(this)
    this.align()
    window.addEventListener("resize", this.schedule)
    this.observer = new MutationObserver(this.schedule)
    this.observer.observe(this.element.closest(".schedule-page") || this.element, { subtree: true, attributes: true, attributeFilter: ["class"] })
  }

  disconnect() {
    window.removeEventListener("resize", this.schedule)
    this.observer?.disconnect()
    if (this.frame) cancelAnimationFrame(this.frame)
    this.reset()
  }

  schedule() {
    if (this.frame) return
    this.frame = requestAnimationFrame(() => {
      this.frame = null
      this.align()
    })
  }

  align() {
    this.reset()
    if (!this.element.offsetParent) return // 1枚の表のほうが出ている

    const lines = new Map()
    this.sectionTargets.forEach((section) => {
      const top = Math.round(section.getBoundingClientRect().top)
      lines.set(top, [...(lines.get(top) || []), section])
    })
    lines.forEach((sections) => { if (sections.length > 1) this.alignLine(sections) })
  }

  alignLine(sections) {
    const tables = sections.map((section) => section.querySelector("table"))
    // 高さを全部読んでから書く
    const offsets = sections.map((section, i) => tables[i].getBoundingClientRect().top - section.getBoundingClientRect().top)
    const groups = new Map()
    tables.forEach((table) => {
      let key = ""
      ;[...table.tHead.rows, ...table.tBodies[0].rows].forEach((row, i) => {
        key += `|${row.dataset.nowFrom || i}-${row.dataset.nowTo || ""}`
        groups.set(key, [...(groups.get(key) || []), { row, height: row.getBoundingClientRect().height }])
      })
    })

    const offset = Math.max(...offsets)
    sections.forEach((section, i) => { if (offset > offsets[i]) section.style.paddingTop = `${offset - offsets[i]}px` })
    groups.forEach((items) => {
      if (items.length < 2) return
      const height = Math.max(...items.map((item) => item.height))
      items.forEach(({ row }) => this.setHeight(row, `${height}px`))
    })
  }

  setHeight(row, height) {
    if (row.dataset.alignHeight === undefined) row.dataset.alignHeight = row.style.height
    row.style.height = height
  }

  // そろえる前の高さ(画面を作ったときの高さ)に戻す
  reset() {
    this.sectionTargets.forEach((section) => { section.style.paddingTop = "" })
    this.element.querySelectorAll("tr[data-align-height]").forEach((row) => {
      row.style.height = row.dataset.alignHeight
      delete row.dataset.alignHeight
    })
  }
}
