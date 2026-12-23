import { Controller } from "@hotwired/stimulus"

// 表のチェックをまとめて付け外しし、選んだ人数をボタンに出す。
// JavaScript が動かなくても、1つずつチェックして送ることはできる。
// confirm の値(「%{count}人を出勤にします。」など)があれば、送る前の確認(data-turbo-confirm)に選んだ人数を入れる
// 勤務を選ぶ欄(shift)があれば、選んだ勤務にもう入っている人(data-shift-ids)のチェック欄を隠す。
// 「休みの人を全て」は、どの勤務にも出勤していない人(data-resting)だけに付ける(ほかの勤務の人を巻き込まない)
export default class extends Controller {
  static targets = ["all", "item", "count", "submit", "shift"]
  static values = { confirm: String }

  connect() { this.update() }

  toggleAll() {
    this.restingItems.forEach(item => { item.checked = this.allTarget.checked })
    this.update()
  }

  // 休みの人のチェック欄
  get restingItems() {
    return this.itemTargets.filter(item => item.dataset.resting === "true")
  }

  hideAttending() {
    if (!this.hasShiftTarget) return

    this.itemTargets.forEach(item => {
      const attending = (item.dataset.shiftIds || "").split(" ").includes(this.shiftTarget.value)
      item.hidden = item.disabled = attending
      if (attending) item.checked = false
    })
  }

  update() {
    this.hideAttending()
    const checked = this.itemTargets.filter(item => item.checked).length
    if (this.hasCountTarget) this.countTarget.textContent = checked > 0 ? `（${checked}人）` : ""
    if (this.hasSubmitTarget) this.submitTarget.disabled = checked === 0
    const form = this.hasSubmitTarget ? this.submitTarget.form : null
    if (form && this.confirmValue && checked > 0) form.dataset.turboConfirm = this.confirmValue.replace("%{count}", checked)
    if (this.hasAllTarget) {
      const resting = this.restingItems
      const restingChecked = resting.filter(item => item.checked).length
      this.allTarget.checked = restingChecked > 0 && restingChecked === resting.length
      this.allTarget.indeterminate = restingChecked > 0 && restingChecked < resting.length
      this.allTarget.disabled = resting.length === 0
    }
  }
}
