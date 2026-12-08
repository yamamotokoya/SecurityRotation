import { Controller } from "@hotwired/stimulus"

// 申し込み画面(/apply)で「まず無料で試す(personal)」「法人」の選んだほうだけを出す。
// 年払いでアカウントが書いてあれば、初年度の値引きの対象だと出す(値引きの文は、個人プランを支払い中の会社で
// ログインしているときだけ画面にある)。
// JavaScript が動かなくても、両方が出たままで送れる(試すを選んで送ると、お試しの案内へ移る)。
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
