import { Controller } from "@hotwired/stimulus"

// 共有リンクのコピー。navigator.clipboard はアプリ内ブラウザなどで断られることが
// あるので、だめなら execCommand("copy") を試し、それも失敗したらリンクを選択した
// 状態にして、自分でコピーしてもらう。
export default class extends Controller {
  static targets = ["source", "button"]

  async copy() {
    const text = this.sourceTarget.value

    if (await this.writeClipboard(text) || this.execCopy()) {
      this.showResult("コピーしました")
    } else {
      this.sourceTarget.focus()
      this.sourceTarget.select()
      this.showResult("選択しました。長押し(右クリック)でコピーしてください")
    }
  }

  async writeClipboard(text) {
    if (!navigator.clipboard?.writeText) return false
    try {
      await navigator.clipboard.writeText(text)
      return true
    } catch {
      return false
    }
  }

  execCopy() {
    this.sourceTarget.focus()
    this.sourceTarget.select()
    this.sourceTarget.setSelectionRange(0, this.sourceTarget.value.length)
    try {
      return document.execCommand("copy")
    } catch {
      return false
    } finally {
      window.getSelection()?.removeAllRanges()
    }
  }

  showResult(message) {
    this.buttonTarget.textContent = message
    clearTimeout(this.timer)
    this.timer = setTimeout(() => { this.buttonTarget.textContent = "コピー" }, 4000)
  }

  disconnect() {
    clearTimeout(this.timer)
  }
}
