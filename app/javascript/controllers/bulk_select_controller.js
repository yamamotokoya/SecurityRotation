import { Controller } from "@hotwired/stimulus"

// 表のチェックをまとめて付け外しし、選んだ人数をボタンに出す。
// JavaScript が動かなくても、1つずつチェックして送ることはできる。
export default class extends Controller {
  static targets = ["all", "item", "count", "submit"]

  connect() { this.update() }

  toggleAll() {
    this.itemTargets.forEach(item => { item.checked = this.allTarget.checked })
    this.update()
  }

  update() {
    const checked = this.itemTargets.filter(item => item.checked).length
    if (this.hasCountTarget) this.countTarget.textContent = checked > 0 ? `（${checked}人）` : ""
    if (this.hasSubmitTarget) this.submitTarget.disabled = checked === 0
    if (this.hasAllTarget) {
      this.allTarget.checked = checked > 0 && checked === this.itemTargets.length
      this.allTarget.indeterminate = checked > 0 && checked < this.itemTargets.length
      this.allTarget.disabled = this.itemTargets.length === 0
    }
  }
}
