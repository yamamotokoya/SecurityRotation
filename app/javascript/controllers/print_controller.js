import { Controller } from "@hotwired/stimulus"

// 「印刷する / PDF で保存」のボタン(「会社に頼む」ための1枚)。ブラウザの印刷の画面を開き、
// そこで紙に印刷するか「PDF に保存」を選んでもらう(PDF をサーバーで作るライブラリは使わない)。
// JavaScript が動かないと押しても何も起きないので、ボタンは hidden で置き、動くときだけ出す
export default class extends Controller {
  connect() {
    this.element.hidden = false
  }

  print() {
    window.print()
  }
}
