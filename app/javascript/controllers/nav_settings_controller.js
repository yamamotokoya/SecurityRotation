import { Controller } from "@hotwired/stimulus"

// 上の帯の「設定▾」(details)。開け閉めは details のままで、JavaScript が無くても使える。
// ここでは、外を押したとき・Esc を押したとき・画面を移るときに閉じるだけ
export default class extends Controller {
  closeOutside(event) {
    if (this.element.open && !this.element.contains(event.target)) this.element.open = false
  }

  // 前の画面に戻ったとき、開いたまま出ないようにする(Turbo の保存する画面を閉じておく)
  reset() { this.element.open = false }

  close() {
    if (!this.element.open) return
    this.element.open = false
    this.element.querySelector("summary")?.focus()
  }
}
