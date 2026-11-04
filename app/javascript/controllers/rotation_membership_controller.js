import { Controller } from "@hotwired/stimulus"

// 配置場所の画面で「例外専用」にチェックしたとき、配置タイプの欄を丸ごと隠す
// （例外専用の配置場所の型はサーバー側でも既定値に戻すので、隠すのは見た目の整理のため）。
export default class extends Controller {
  static targets = ["normalPanel"]

  connect() {
    this.update()
  }

  update() {
    if (this.hasNormalPanelTarget) {
      this.normalPanelTarget.hidden = !!this.exceptionOnlyCheckbox()?.checked
    }
  }

  exceptionOnlyCheckbox() {
    return this.element.querySelector('input[name="post[exception_only]"][type="checkbox"]')
  }
}
