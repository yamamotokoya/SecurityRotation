import { Controller } from "@hotwired/stimulus"

// 時間割の「見る」と「直す」の切り替え。
// ふだんは「見る」状態(.is-viewing)で、コマの分数の入力・✎・名札の入れ替え(押す・ドラッグ)を止めて隠す。
// ［直す］を押すと出し、［直すのを終える］で隠す。
// 入れ替えのあとは画面を読み込み直すので、直している途中はこのタブの中だけ覚えておく
// (sessionStorage。新しく開いた画面は「見る」から始まる)。
// JS が動かないときはこのコントローラーが付かず、今までどおり全部出る
const STORAGE_KEY = "rotepon:schedule-editing"

export default class extends Controller {
  static targets = ["toggle", "label", "status"]

  connect() {
    this.toggleTargets.forEach((button) => { button.hidden = false })
    this.apply(this.restore())
  }

  toggle() {
    const editing = this.element.classList.contains("is-viewing")
    this.apply(editing)
    this.remember(editing)
  }

  apply(editing) {
    this.element.classList.toggle("is-viewing", !editing)
    this.element.classList.toggle("is-editing", editing)
    this.toggleTargets.forEach((button) => button.setAttribute("aria-pressed", String(editing)))
    this.labelTargets.forEach((label) => { label.textContent = editing ? "直すのを終える" : "直す" })
    this.statusTargets.forEach((status) => {
      status.hidden = !editing
      status.textContent = editing ? "直しています。名札を押すか長押しで動かして入れ替え、時間の下の分数でコマの長さを変えられます。" : ""
    })
    // 選びかけの名札があれば外す(tap_swap_controller.js)
    if (!editing) document.querySelectorAll(".tap-swap-guide").forEach((el) => el.remove())
    if (!editing) document.querySelectorAll(".tap-swap-selected").forEach((el) => el.classList.remove("tap-swap-selected"))
  }

  restore() {
    try {
      return window.sessionStorage.getItem(STORAGE_KEY) === "1"
    } catch {
      return false
    }
  }

  remember(editing) {
    try {
      if (editing) window.sessionStorage.setItem(STORAGE_KEY, "1")
      else window.sessionStorage.removeItem(STORAGE_KEY)
    } catch {
      // 保存できない(プライベートブラウズなど)ときは、覚えないだけ
    }
  }
}
