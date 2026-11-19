import { Controller } from "@hotwired/stimulus"

// 時間割の「見る」と「編集する」の切り替え。
// ふだんは「見る」状態(.is-viewing)で、コマの分数の入力・✎・名札の入れ替え(押す・ドラッグ)を止めて隠す。
// ［編集する］を押すと出し、［編集を終える］で隠す。画面の上と各班の見出しの横のボタンは、どれを押しても同じ。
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
    this.labelTargets.forEach((label) => { label.textContent = editing ? "編集を終える" : "編集する" })
    this.statusTargets.forEach((status) => {
      status.hidden = !editing
      status.textContent = editing ? "編集しています。名札やマスを押して入れ替え・配置の変更ができます。終わったら［編集を終える］を押してください。" : ""
    })
    // 選びかけの名札があれば外す(tap_swap_controller.js)
    if (!editing) document.querySelectorAll(".tap-swap-guide").forEach((el) => el.remove())
    if (!editing) document.querySelectorAll(".tap-swap-selected").forEach((el) => el.classList.remove("tap-swap-selected"))
    // 人ごとの表の選ぶ欄も閉じる(person_edit_controller.js。次に［編集する］を押したとき、前の選びが残らないように)
    if (!editing) this.element.querySelectorAll(".person-edit-panel").forEach((panel) => { panel.hidden = true })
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
