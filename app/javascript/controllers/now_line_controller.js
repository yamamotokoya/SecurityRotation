import { Controller } from "@hotwired/stimulus"

// 時間割の表に、今の時刻の線を引き、終わったコマを薄くする(人ごと・場所ごと・班ごとの表)。
// 時刻はどれも「勤務日の0時からの分」(夜勤の翌02:00 は 1560。決まりは ShiftClock の先頭)。
//   dayStart … 勤務日の0時の時刻(ミリ秒)。今日と前の日(夜勤が続いているかもしれない)の表にだけ付く
//   [data-now-row]   … 線を引く行(data-now-from / data-now-to)
//   [data-now-until] … その分を過ぎたら薄くするセル・行
// 表の始まりから終わりまでの間だけ線を引き、薄くする。ほかの時間・ほかの日は何もしない。
// 動きは付けず、1分ごとに置き直すだけ(動きを減らす設定でも変わらない)
export default class extends Controller {
  static values = { dayStart: Number }

  connect() {
    this.line = document.createElement("div")
    this.line.className = "now-line"
    this.line.setAttribute("aria-hidden", "true")
    this.label = document.createElement("span")
    this.label.className = "now-line-label"
    this.line.appendChild(this.label)
    this.line.hidden = true
    this.element.appendChild(this.line)

    this.update = this.update.bind(this)
    this.update()
    this.timer = window.setInterval(this.update, 60 * 1000)
    this.onVisible = () => { if (document.visibilityState === "visible") this.update() }
    document.addEventListener("visibilitychange", this.onVisible)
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
    this.line?.remove()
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
    rows.forEach((row) => row.classList.remove("is-now"))

    const row = live && rows.find((r) => Number(r.dataset.nowFrom) <= now && now < Number(r.dataset.nowTo))
    if (!row) {
      this.line.hidden = true
      return
    }

    row.classList.add("is-now")
    const from = Number(row.dataset.nowFrom)
    const to = Number(row.dataset.nowTo)
    const box = this.element.getBoundingClientRect()
    const rect = row.getBoundingClientRect()
    const top = rect.top - box.top + rect.height * ((now - from) / (to - from))
    this.line.style.top = `${Math.round(top)}px`
    this.label.textContent = `今 ${this.clock(now)}`
    this.line.hidden = false
  }

  clock(minutes) {
    const whole = Math.floor(minutes)
    const hh = String(Math.floor(whole / 60) % 24).padStart(2, "0")
    const mm = String(whole % 60).padStart(2, "0")
    return `${whole >= 24 * 60 ? "翌" : ""}${hh}:${mm}`
  }
}
