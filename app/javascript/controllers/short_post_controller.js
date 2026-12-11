import { Controller } from "@hotwired/stimulus"

// 配置場所の登録・編集で、必要な時間が1コマ以内(短い配置。Post#short_on?)のとき、
// 交代あり・交代なしの選択が効かないことを出す(その時間に休憩中のスタッフが入るため)。
// 1コマは、この配置場所の交代の間隔(Post#slot_minutes)。休憩の時間を決めた交代なしの配置は今までどおりなので出さない
export default class extends Controller {
  static targets = ["needStart", "needEnd", "breakStart", "breakEnd", "types", "note"]
  static values = { slot: Number }

  connect() { this.update() }

  update() {
    const start = this.minutes(this.needStartTarget.value)
    let end = this.minutes(this.needEndTarget.value)
    const fixed = this.element.querySelector("input[name='post[rotation_type]'][value='fixed']")?.checked
    const withBreak = fixed && this.hasBreakStartTarget && this.breakStartTarget.value && this.breakEndTarget.value
    let short = false
    if (start !== null && end !== null && !withBreak) {
      if (end <= start) end += 24 * 60
      short = end - start <= this.slotValue
    }
    if (this.hasNoteTarget) this.noteTarget.hidden = !short
    if (this.hasTypesTarget) this.typesTarget.classList.toggle("is-muted", short)
  }

  minutes(text) {
    const match = /^(\d{1,2}):(\d{2})/.exec(text || "")
    return match ? Number(match[1]) * 60 + Number(match[2]) : null
  }
}
