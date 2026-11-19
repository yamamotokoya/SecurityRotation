import { Controller } from "@hotwired/stimulus"

// 時間割の見出しの行(人の名前・配置場所)を、画面を下へ動かしても上(紺の帯の下)に貼り付けて見せる。
// 時間割は1枚で全部の行を出し、縦は画面のスクロールだけにした(表の中と外で2回スクロールしない。班長の声)。
// 人が多い表は横だけ表の中で動かすので、CSS の position: sticky では見出しを画面に貼り付けられない
// (横に動かす枠が、縦の貼り付けの基準になってしまう)。そこで見出しの写しを画面の上に重ね、横の位置を表に合わせて動かす。
// - 写しは、表の見出しが画面の上に隠れてから、表の下の端が来るまでの間だけ出す
// - 左の時刻の見出し(角のマス)は、横に動かしても左に残す(表の時刻の列と同じ)
// - 写しの見出しを押すと、表の見出しを押したことにする(人ごとの表の名前を2人押す入れ替えなど)
// - 印刷では出さない(CSS の .sticky-head-bar)
// 共有リンクの画面は Stimulus を読まないので、同じことを画面の中の小さな JS で行う(shared_schedules/show)
export default class extends Controller {
  connect() {
    this.table = this.element.querySelector("table")
    this.thead = this.table?.tHead
    if (!this.thead) return

    this.bar = document.createElement("div")
    this.bar.className = "sticky-head-bar"
    this.bar.setAttribute("aria-hidden", "true")
    this.bar.hidden = true
    this.cloneTable = document.createElement("table")
    this.cloneTable.className = `${this.table.className} sticky-head-clone`
    this.bar.appendChild(this.cloneTable)
    this.bar.addEventListener("click", (event) => this.forward(event))
    // 画面の中(「見る」「編集する」の印の下)に置き、編集するときだけ出すリンクなどの決まりが写しにも効くようにする
    ;(this.element.closest(".schedule-page") || document.body).appendChild(this.bar)

    this.update = this.update.bind(this)
    this.rebuild = this.rebuild.bind(this)
    this.rebuild()
    window.addEventListener("scroll", this.update, { passive: true })
    window.addEventListener("resize", this.rebuild)
    this.element.addEventListener("scroll", this.update, { passive: true })
    // 「編集する」に切り替えると列の幅・行の高さが変わるので、表の大きさが変わったら作り直す
    if (window.ResizeObserver) {
      this.observer = new ResizeObserver(() => this.rebuild())
      this.observer.observe(this.table)
    }
  }

  disconnect() {
    window.removeEventListener("scroll", this.update)
    window.removeEventListener("resize", this.rebuild)
    this.element.removeEventListener("scroll", this.update)
    this.observer?.disconnect()
    this.bar?.remove()
  }

  // 見出しの写しを作り、列の幅を表に合わせる(表の1行目のマスの幅を列の幅にする)
  rebuild() {
    if (!this.thead) return
    const firstRow = this.table.tBodies[0]?.rows[0]
    const colgroup = document.createElement("colgroup")
    Array.from(firstRow?.cells || []).forEach((cell) => {
      const col = document.createElement("col")
      col.style.width = `${cell.getBoundingClientRect().width}px`
      colgroup.appendChild(col)
    })
    const head = this.thead.cloneNode(true)
    head.querySelectorAll("[id]").forEach((el) => el.removeAttribute("id"))
    // 写しを押したときは forward で表の見出しを押す。写しには動きを付けない
    head.querySelectorAll("[data-action]").forEach((el) => el.removeAttribute("data-action"))
    head.querySelectorAll("th").forEach((th) => {
      const height = this.originalOf(th, head)?.getBoundingClientRect().height
      if (height) th.style.height = `${height}px`
    })
    this.cloneTable.replaceChildren(colgroup, head)
    this.cloneTable.style.width = `${this.table.getBoundingClientRect().width}px`
    this.update()
  }

  update() {
    if (!this.thead) return
    const navbar = document.querySelector(".navbar")
    const top = navbar ? Math.max(0, navbar.getBoundingClientRect().bottom) : 0
    const tableRect = this.table.getBoundingClientRect()
    const headHeight = this.thead.getBoundingClientRect().height
    const show = tableRect.top < top && tableRect.bottom - headHeight > top
    this.bar.hidden = !show
    if (!show) return

    const box = this.element.getBoundingClientRect()
    this.bar.style.top = `${top}px`
    this.bar.style.left = `${box.left}px`
    this.bar.style.width = `${this.element.clientWidth}px`
    const scrollLeft = this.element.scrollLeft
    this.cloneTable.style.transform = `translateX(${-scrollLeft}px)`
    // 左の時刻の見出しは、横に動かしても左に残す
    this.cloneTable.querySelectorAll(".person-corner, .place-corner, .sticky-col").forEach((th) => {
      th.style.transform = `translateX(${scrollLeft}px)`
    })
  }

  // 写しの中の見出しに対応する、表の見出し(同じ行・同じ順番)
  originalOf(th, head) {
    const rowIndex = Array.from(head.rows).indexOf(th.parentElement)
    const cellIndex = Array.from(th.parentElement.cells).indexOf(th)
    return this.thead.rows[rowIndex]?.cells[cellIndex]
  }

  forward(event) {
    const th = event.target.closest("th")
    if (!th) return
    const original = this.originalOf(th, this.cloneTable.tHead)
    original?.click()
  }
}
