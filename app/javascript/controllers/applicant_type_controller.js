import { Controller } from "@hotwired/stimulus"

// 申し込み画面(/apply)で「個人」「法人」の選んだほうだけを出す。
// 年払いで個人プランのアカウントが書いてあれば、初年度の値引きの対象だと出す。
// JavaScript が動かなくても、両方が出たままで送れる(個人を選んで送ると、個人の案内へ移る)。
export default class extends Controller {
  static targets = ["choice", "personal", "corporate", "yearly", "account", "discount"]

  connect() {
    this.refresh()
  }

  refresh() {
    const choice = this.choiceTargets.find((input) => input.checked)?.value
    this.personalTarget.hidden = choice !== "personal"
    this.corporateTarget.hidden = choice !== "corporate"

    if (this.hasDiscountTarget) {
      const yearly = this.hasYearlyTarget && this.yearlyTarget.checked
      const account = this.hasAccountTarget && this.accountTarget.value.trim() !== ""
      this.discountTarget.hidden = !(yearly && account)
    }
  }
}
