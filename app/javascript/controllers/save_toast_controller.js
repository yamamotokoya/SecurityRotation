import { Controller } from "@hotwired/stimulus"

// 押すとすぐ保存されるスイッチ(出勤・休み、配置場所の必要・不要)の「保存しました」の小さな表示。
// スイッチは押すと画面を読み直すが、スクロールの位置はそのままなので、画面の上のお知らせ(フラッシュ)が
// 見えないことがある(スマホで下のほうの人を切り替えたとき)。そこで画面の下に数秒だけ出す。
// - 送ったフォームに data-save-toast が付いているときだけ出す(ほかの保存の画面は今までどおり)
// - 読み直した画面にお知らせ(.flash-notice)があれば「保存しました」、注意(.flash-alert)しか無ければ
//   「保存できませんでした」(理由は画面の上のお知らせのまま。そちらは変えない)
// - 送ったことは sessionStorage に覚えて、読み直したあとの画面で見る(覚えられないときは出さないだけ)
const KEY = "rotepon:save-toast"
const SHOW_MS = 3000
const FRESH_MS = 15000

export default class extends Controller {
  static targets = ["text"]

  connect() {
    this.onSubmitEnd = this.onSubmitEnd.bind(this)
    this.onLoad = this.check.bind(this)
    document.addEventListener("turbo:submit-end", this.onSubmitEnd)
    document.addEventListener("turbo:load", this.onLoad)
    this.check()
  }

  disconnect() {
    document.removeEventListener("turbo:submit-end", this.onSubmitEnd)
    document.removeEventListener("turbo:load", this.onLoad)
    clearTimeout(this.timer)
  }

  onSubmitEnd(event) {
    const form = event.target
    if (!(form instanceof HTMLFormElement) || !form.hasAttribute("data-save-toast")) return
    try {
      window.sessionStorage.setItem(KEY, String(Date.now()))
    } catch {
      // 覚えられないときは出さないだけ(画面の上のお知らせはいつもどおり出る)
    }
  }

  check() {
    let sentAt = null
    try {
      sentAt = window.sessionStorage.getItem(KEY)
      if (sentAt) window.sessionStorage.removeItem(KEY)
    } catch {
      return
    }
    if (!sentAt || Date.now() - Number(sentAt) > FRESH_MS) return

    const saved = document.querySelector(".flash-notice")
    const failed = document.querySelector(".flash-alert")
    if (!saved && !failed) return

    let message = "保存しました"
    if (!saved) message = "保存できませんでした（理由は画面の上に出ています）"
    else if (failed) message = "保存しました（画面の上にお知らせがあります）"

    // 読み上げが拾えるよう、少し待ってから文字を入れる
    clearTimeout(this.timer)
    this.element.classList.toggle("save-toast-failed", !saved)
    this.textTarget.textContent = ""
    this.timer = setTimeout(() => {
      this.textTarget.textContent = message
      this.element.classList.add("is-shown")
      this.timer = setTimeout(() => this.hide(), SHOW_MS)
    }, 100)
  }

  hide() {
    this.element.classList.remove("is-shown")
    this.textTarget.textContent = ""
  }
}
