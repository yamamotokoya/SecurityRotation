import { Controller } from "@hotwired/stimulus"

// ポスト編集画面で「単独交代/循環グループ/固定配置」の選択と、
// 循環グループを選んだ場合の「新しいグループを作る/既存グループに加入する」の
// 表示切り替え・送信対象フィールドの有効/無効を切り替える
export default class extends Controller {
  static targets = ["groupPanel", "newField", "newInput", "existingField", "existingSelect"]

  connect() {
    this.update()
  }

  update() {
    const isMulti = this.selectedRotationType() === "multi_post"
    this.groupPanelTarget.hidden = !isMulti

    const choice = this.selectedGroupChoice()
    const showNew = isMulti && choice === "new"
    const showExisting = isMulti && choice === "existing"

    this.newFieldTarget.hidden = !showNew
    this.newInputTarget.disabled = !showNew

    if (this.hasExistingFieldTarget) {
      this.existingFieldTarget.hidden = !showExisting
      this.existingSelectTarget.disabled = !showExisting
    }
  }

  selectedRotationType() {
    return this.element.querySelector('input[name="post[rotation_type]"]:checked')?.value
  }

  selectedGroupChoice() {
    return this.element.querySelector('input[name="group_choice"]:checked')?.value
  }
}
