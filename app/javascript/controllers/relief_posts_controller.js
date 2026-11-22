import { Controller } from "@hotwired/stimulus"

// 休憩回しの登録: ローテーションの休憩回しが入る配置場所。
// 1つの配置場所に付けられるローテーションは1つなので、チェックすると、ほかのローテーションのチェックを外す(こちらへ移る)。
// あわせて「◯◯で担当」の小さな印を付け直す。JavaScript が動かなくても、2つ同時に送ればサーバーが保存せずに知らせる。
export default class extends Controller {
  static targets = ["check", "owner"]

  move(event) {
    const box = event.target
    if (box.checked) {
      this.checkTargets.forEach(other => {
        if (other !== box && other.dataset.postId === box.dataset.postId) other.checked = false
      })
    }
    this.refresh()
  }

  refresh() {
    this.ownerTargets.forEach(owner => {
      const names = this.checkTargets
        .filter(box => box.checked && box.dataset.postId === owner.dataset.postId && box.dataset.rotation !== owner.dataset.rotation)
        .map(box => box.dataset.rotation)
      owner.textContent = names.length > 0 ? `${names.join("・")}で担当` : ""
      owner.hidden = names.length === 0
    })
  }
}
