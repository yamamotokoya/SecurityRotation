import { Controller } from "@hotwired/stimulus"

// 表のチェックをまとめて付け外しし、選んだ人数をボタンに出す。
// JavaScript が動かなくても、1つずつチェックして送ることはできる。
// confirm の値(「%{count}人を出勤にします。」など)があれば、送る前の確認(data-turbo-confirm)に選んだ人数を入れる
export default class extends Controller {
  static targets = ["all", "item", "count", "submit"]
  static values = { confirm: String }

  connect() { this.update() }

  toggleAll() {
    this.itemTargets.forEach(item => { item.checked = this.allTarget.checked })
    this.update()
  }

  update() {
    const checked = this.itemTargets.filter(item => item.checked).length
    if (this.hasCountTarget) this.countTarget.textContent = checked > 0 ? `（${checked}人）` : ""
    if (this.hasSubmitTarget) this.submitTarget.disabled = checked === 0
    const form = this.hasSubmitTarget ? this.submitTarget.form : null
    if (form && this.confirmValue && checked > 0) form.dataset.turboConfirm = this.confirmValue.replace("%{count}", checked)
    if (this.hasAllTarget) {
      this.allTarget.checked = checked > 0 && checked === this.itemTargets.length
      this.allTarget.indeterminate = checked > 0 && checked < this.itemTargets.length
      this.allTarget.disabled = this.itemTargets.length === 0
    }
  }
}
