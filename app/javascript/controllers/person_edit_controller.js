import { Controller } from "@hotwired/stimulus"
import { showEditHint } from "controllers/tap_swap_controller"

// 人ごとの表の［編集する］(rotation_groups/_person_board・PersonEditHelper)。
// - マスを押すと選び、下に選ぶ欄を出す: このコマだけ、ほかの配置場所・休憩・待機・通常に戻す(場所ごとの表の ✎ と同じ送り先)。
//   持ち場のマスなら、元の配置場所を「だれかで埋める／空けたままにする」も選べる(fill_original)
// - 選んだまま、ほかの人のマスを押すと、2人の担当を入れ替える(場所ごとの表と同じ PATCH /schedule_slots/:id/swap)
// - 同じマスをもう一度押すか［やめる］で、選ぶのをやめる
// 続き(同じ配置場所が続く間)の途中のマスでも、押したマスの時間のコマだけを変える(data-edit-slot-id がそのコマ)。
// 「見る」状態(schedule_edit_controller.js)では選ばず、［編集する］を押すよう短く案内する(配置場所の名前はその配置場所の時間割へのリンク)
export default class extends Controller {
  static targets = ["panel", "title", "form", "staff", "start", "fill", "origin", "select", "submit"]

  pick(event) {
    const cell = event.currentTarget
    const onLink = event.target.closest("a")
    if (cell.closest(".is-viewing")) {
      // 「見る」のときは、配置場所の名前を押すとその配置場所の時間割へ移る。ほかのところは［編集する］を案内する
      if (!onLink) showEditHint()
      return
    }
    // 編集しているときは、配置場所の名前を押してもページを移らず、マスを選ぶ
    if (onLink) event.preventDefault()
    if (this.selected === cell) {
      this.cancel()
      return
    }
    // 選んだまま、ほかの人のマスを押したら入れ替える(同じ人のマスなら、そのマスを選び直す)
    if (this.selected && this.selected.dataset.editStaffId !== cell.dataset.editStaffId) {
      this.swap(this.selected, cell)
      return
    }
    this.select(cell)
  }

  select(cell) {
    this.selected?.classList.remove("tap-swap-selected")
    this.selected = cell
    cell.classList.add("tap-swap-selected")

    const data = cell.dataset
    this.titleTarget.textContent = `${data.editStaffName}さん ${data.editRange} ${data.editPlace}`
    this.formTarget.action = data.editUrl
    this.staffTarget.value = data.editStaffId
    this.startTarget.value = data.editStart

    // 持ち場から抜けるときだけ、元の配置場所をどうするかを選ぶ(休憩・待機のマスでは送らない)
    const duty = data.editDuty === "1"
    this.fillTarget.hidden = !duty
    // 入っている例外の「埋める／空けたまま」を選んだ状態にする(無ければどちらも選ばない = 今までどおり)
    this.fillTarget.querySelectorAll("input").forEach((input) => {
      input.disabled = !duty
      input.checked = input.value === data.editFill
    })
    if (this.hasOriginTarget) this.originTarget.textContent = data.editPlace

    // 例外が入っているマスは、今の例外を選んだ状態にし、空の選択肢は「通常に戻す」にする
    const current = data.editCurrent || ""
    const blank = this.selectTarget.options[0]
    blank.textContent = current ? "（通常のローテーション順に戻す）" : "（選んでください）"
    this.overridden = Boolean(current)
    this.selectTarget.value = current
    this.changed()

    this.panelTarget.hidden = false
  }

  changed() {
    // 例外の無いマスで何も選んでいないときは送れない(送っても何も変わらない)
    this.submitTarget.disabled = !this.overridden && this.selectTarget.value === ""
  }

  cancel() {
    this.selected?.classList.remove("tap-swap-selected")
    this.selected = null
    if (this.hasPanelTarget) this.panelTarget.hidden = true
  }

  async swap(source, target) {
    this.cancel()
    const csrfToken = document.querySelector('meta[name="csrf-token"]')?.content
    try {
      const response = await fetch(`/schedule_slots/${source.dataset.editSlotId}/swap`, {
        method: "PATCH",
        headers: { "Content-Type": "application/json", "X-CSRF-Token": csrfToken },
        body: JSON.stringify({ target_slot_id: target.dataset.editSlotId })
      })
      if (!response.ok) {
        const data = await response.json().catch(() => ({}))
        alert(data.message || "入れ替えに失敗しました。")
        return
      }
      window.location.reload()
    } catch (error) {
      console.error("Person swap error:", error)
      alert("入れ替えに失敗しました。")
    }
  }

  disconnect() {
    this.cancel()
  }
}
