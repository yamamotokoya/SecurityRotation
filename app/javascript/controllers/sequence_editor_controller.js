import { Controller } from "@hotwired/stimulus"
import Sortable from "sortablejs"

// 循環グループの巡回順序編集画面（rotation_groups#edit_sequence）用。
// ドラッグで並べ替え、「＋ 休憩を挟む」ボタンで任意の位置に休憩枠を
// 追加できるようにする。各<li>内のhidden input(name="sequence_items[]")
// がDOM順のまま送信されるため、並び替え自体はサーバーに問い合わせる
// 必要がない（フォーム送信時に一度だけ更新する）。
export default class extends Controller {
  static targets = ["list", "restTemplate"]

  connect() {
    this.sortable = new Sortable(this.listTarget, {
      animation: 150,
      handle: ".seq-drag-handle",
      ghostClass: "sortable-ghost",
      chosenClass: "sortable-chosen"
    })
  }

  disconnect() {
    this.sortable?.destroy()
  }

  addRest() {
    const node = this.restTemplateTarget.content.cloneNode(true)
    this.listTarget.appendChild(node)
  }

  remove(event) {
    event.target.closest("li").remove()
  }
}
