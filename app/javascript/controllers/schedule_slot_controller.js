import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  static targets = ["select"]
  static values = { url: String }

  update() {
    const selectedValue = this.selectTarget.value
    const csrfToken = document.querySelector('meta[name="csrf-token"]').content

    this.element.classList.add("updating")

    fetch(this.urlValue, {
      method: "PATCH",
      headers: {
        "Content-Type": "application/json",
        "X-CSRF-Token": csrfToken,
        "Accept": "application/json"
      },
      body: JSON.stringify({
        schedule_slot: { selection: selectedValue }
      })
    })
    .then(response => {
      if (!response.ok) throw new Error("更新失敗")
      return response.json()
    })
    .then(data => {
      this.element.classList.remove("updating")
      this.element.classList.add("saved-success")
      setTimeout(() => this.element.classList.remove("saved-success"), 1000)

      // ★ 返ってきた color_class で背景色クラスを差し替え
      this.updateCellClass(data.color_class)
      
      this.selectTarget.value = data.display_name
    })
    .catch(error => {
      this.element.classList.remove("updating")
      alert("保存に失敗しました。")
      console.error(error)
    })
  }

  // ★ パレットクラスを削除して付け替える関数
  updateCellClass(newColorClass) {
    // 既存のパレット/状態クラスをすべて削除
    const classesToRemove = Array.from(this.element.classList).filter(c => c.startsWith("cell-"))
    this.element.classList.remove(...classesToRemove)
    
    // 新しい色クラスを追加
    if (newColorClass) {
      this.element.classList.add(newColorClass)
    }
  }
}