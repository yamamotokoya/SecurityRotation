import { Controller } from "@hotwired/stimulus"

// スマホの上の帯: 1列に並べて横にスクロールする。
// 開いている画面の名前(会社の設定・記録など右のほう)が隠れないよう、見える位置まで送る
export default class extends Controller {
  connect() {
    const active = this.element.querySelector(".nav-link-active")
    if (!active || this.element.scrollWidth <= this.element.clientWidth) return

    const box = this.element.getBoundingClientRect()
    const right = active.getBoundingClientRect().right - box.left + this.element.scrollLeft
    if (right > this.element.clientWidth - 28) {
      this.element.scrollLeft = right - this.element.clientWidth + 40
    }
  }
}
