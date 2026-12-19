import { Controller } from "@hotwired/stimulus"

// パスワードの［表示する］。打った文字を見て確かめられるようにする(申し込みの画面)。
// JavaScript が動かないときはボタンを出さない(hidden のまま)
export default class extends Controller {
  static targets = ["input", "button"]

  connect() {
    this.buttonTarget.hidden = false
  }

  toggle() {
    const showing = this.inputTarget.type === "text"
    this.inputTarget.type = showing ? "password" : "text"
    this.buttonTarget.textContent = showing ? "表示する" : "隠す"
    this.buttonTarget.setAttribute("aria-pressed", String(!showing))
  }
}
