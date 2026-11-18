import { Controller } from "@hotwired/stimulus"

// 時間割の表で、今の時刻を含むコマ(行)に色を付け、終わったコマを薄くする(人ごと・場所ごと・班ごとの表)。
// 現場の声: 線より、今のコマの行に色が付いているほうが分かりやすい(今が 8:45 なら 8:30〜9:00 の行)。
// 時刻はどれも「勤務日の0時からの分」(夜勤の翌02:00 は 1560。決まりは ShiftClock の先頭)。
//   dayStart … 勤務日の0時の時刻(ミリ秒)。今日と前の日(夜勤が続いているかもしれない)の表にだけ付く
//   [data-now-row]   … 今のコマを探す行(data-now-from / data-now-to)。今の行には is-now を付ける
//   [data-now-until] … その分を過ぎたら薄くするセル・行
//   [data-now-cell]  … 今の時刻を含めば、マスまるごとに色を付けて枠で囲む(is-now-cell。data-now-from / data-now-to)
// 開いたときの今の行・マスは、画面を作るときにも印を付けている(JS が動く前から見える)。ここでは1分ごとに置き直す。
// 場所ごとの表(1行が1コマ)は、今の行の高さに合わせた帯(.now-band)を表の上に重ねる。帯は左の時刻の列・見出しの下に隠れる。
// 人ごとの表は1つのマスが何行にもまたがる(rowspan)ので、横一本の帯だと、つながったマスが途中で切れて見える。
// そこで帯は使わず(band: false)、今の時刻を含むマスを1つずつ、つながったマスはまるごと色付けする。
// 動きは付けず、置き直すだけ(動きを減らす設定でも変わらない)
export default class extends Controller {
  static values = { dayStart: Number, band: { type: Boolean, default: true } }

  connect() {
    this.update = this.update.bind(this)
    this.timer = window.setInterval(this.update, 60 * 1000)
    this.onVisible = () => { if (document.visibilityState === "visible") this.update() }
    document.addEventListener("visibilitychange", this.onVisible)
    if (!this.bandValue) {
      this.update()
      return
    }

    this.band = document.createElement("div")
    this.band.className = "now-band"
    this.band.setAttribute("aria-hidden", "true")
    this.band.hidden = true
    this.element.appendChild(this.band)

    this.update()
    // 「直す」に切り替えると行の高さが変わるので、表の大きさが変わったら置き直す
    if (window.ResizeObserver) {
      this.observer = new ResizeObserver(() => this.update())
      this.observer.observe(this.element)
    }
  }

  disconnect() {
    window.clearInterval(this.timer)
    document.removeEventListener("visibilitychange", this.onVisible)
    this.observer?.disconnect()
    this.band?.remove()
  }

  update() {
    const now = (Date.now() - this.dayStartValue) / 60000
    const rows = [...this.element.querySelectorAll("[data-now-row]")]
    if (rows.length === 0) return

    const first = Number(rows[0].dataset.nowFrom)
    const last = Math.max(...rows.map((row) => Number(row.dataset.nowTo)))
    const live = now >= first && now < last

    this.element.querySelectorAll("[data-now-until]").forEach((el) => {
      el.classList.toggle("is-past", live && Number(el.dataset.nowUntil) <= now)
    })
    this.element.querySelectorAll("[data-now-cell]").forEach((el) => {
      el.classList.toggle("is-now-cell", Number(el.dataset.nowFrom) <= now && now < Number(el.dataset.nowTo))
    })

    const current = live && rows.find((r) => Number(r.dataset.nowFrom) <= now && now < Number(r.dataset.nowTo))
    rows.forEach((row) => {
      const isNow = row === current
      row.classList.toggle("is-now", isNow)
      if (isNow) row.setAttribute("aria-current", "time")
      else row.removeAttribute("aria-current")
    })

    if (!this.band) return
    if (!current) {
      this.band.hidden = true
      return
    }

    const box = this.element.getBoundingClientRect()
    const rect = current.getBoundingClientRect()
    this.band.style.top = `${Math.round(rect.top - box.top)}px`
    this.band.style.height = `${Math.round(rect.height)}px`
    this.band.hidden = false
  }
}
