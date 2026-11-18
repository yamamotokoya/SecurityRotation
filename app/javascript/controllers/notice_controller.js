import { Controller } from "@hotwired/stimulus"

// 時間割の「お知らせ（◯件）」(rotation_groups/_notice_box)の開け閉めを、このタブの中だけ覚える。
// 入れ替えのあとは画面を読み込み直すので、開いて読みながら直しているときに閉じてしまわないように。
// 新しく開いた画面は閉じた状態から始まる(sessionStorage。schedule_edit_controller.js と同じ考え方)
const PREFIX = "rotepon:notice-open:"

export default class extends Controller {
  static values = { key: String }

  connect() {
    try {
      if (window.sessionStorage.getItem(PREFIX + this.keyValue) === "1") this.element.open = true
    } catch {
      // 覚えられない(プライベートブラウズなど)ときは、閉じたまま
    }
  }

  remember() {
    try {
      if (this.element.open) window.sessionStorage.setItem(PREFIX + this.keyValue, "1")
      else window.sessionStorage.removeItem(PREFIX + this.keyValue)
    } catch {
      // 覚えられないときは、覚えないだけ
    }
  }
}
