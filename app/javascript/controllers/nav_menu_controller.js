import { Controller } from "@hotwired/stimulus"

// スマホの上の帯: 「その他」を押すと、会社の設定・使い方・ログアウトの段を開け閉めする。
// JavaScript が動いたときだけボタンを出して段を畳む(動かないときは全部見えたまま)
export default class extends Controller {
  connect() {
    this.navbar = this.element.closest(".navbar")
    this.element.hidden = false
    // 「戻る」で前の画面が開いたままの姿で戻ってきても、閉じた状態から始める
    this.navbar?.classList.remove("nav-account-open")
    this.element.setAttribute("aria-expanded", "false")
    this.navbar?.classList.add("nav-collapsible")
  }

  disconnect() {
    this.navbar?.classList.remove("nav-collapsible", "nav-account-open")
  }

  toggle() {
    const open = this.navbar.classList.toggle("nav-account-open")
    this.element.setAttribute("aria-expanded", open ? "true" : "false")
  }
}
