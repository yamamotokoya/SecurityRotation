import { Controller } from "@hotwired/stimulus"
import { showEditHint, clearStaffPick } from "controllers/tap_swap_controller"
import { openSlotMenu, closeSlotMenu } from "controllers/slot_menu"

// 人ごとの表の［編集する］(rotation_groups/_person_board・PersonEditHelper)。
// - マスを押すと、小さな選択(slot_menu.js)を出す: ほかの人と入れ替える・休憩にする・必要な時間の配置場所に回す・元に戻す。
//   「ほかの人と入れ替える」を選ぶと、そのマスを選んだ状態にし、下に案内の欄を出す
// - 選んだまま、同じ時刻のほかの人のマスを押すと、2人の担当を入れ替える(場所ごとの表と同じ PATCH /schedule_slots/:id/swap)。
//   違う時刻のマスは入れ替えの相手にしない(案内を出す)
// - 同じマスをもう一度押すか［やめる］で、選ぶのをやめる。［編集を終える］でも選びと欄を消す(schedule_edit_controller.js)
// - 時刻のマスを押すと、その時刻から始まるコマの長さを変える欄を出す(班ごと。中身は時刻のマスの template)
// 続き(同じ配置場所が続く間)の途中のマスでも、押したマスの時間のコマだけを変える(data-edit-slot-id がそのコマ)。
// 「見る」状態では選ばず、［編集する］を押すよう短く案内する(配置場所の名前はその配置場所の時間割へのリンク)
export default class extends Controller {
  static targets = ["panel", "title", "timePanel", "timeTitle", "timeForms"]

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
    // 列の見出しの名前(2人の1日の入れ替え)を選んでいたら、その選びはやめる
    clearStaffPick()

    // ［編集を終える］で選びが外れていたら、選んでいないことにする
    if (this.selected && !this.selected.classList.contains("tap-swap-selected")) this.selected = null
    if (this.selected === cell) {
      this.cancel()
      return
    }
    if (this.selected && this.selected.dataset.editStaffId !== cell.dataset.editStaffId) {
      // 入れ替えは同じ時刻のマスどうしだけ(違う時刻どうしは、時間割がずれる)
      if (this.selected.dataset.editStart !== cell.dataset.editStart) {
        showEditHint(`入れ替えられるのは、同じ時刻（${this.selected.dataset.editStart}）のマスどうしです`)
        return
      }
      this.swap(this.selected, cell)
      return
    }
    if (this.selected) {
      this.select(cell)
      return
    }
    // 選択を開いたまま、同じ時刻のほかの人のマスを押したときも、そのまま入れ替える(「2つ押すだけ」。2026-11-27)
    const open = document.querySelector("td.slot-menu-open[data-edit-slot-id]")
    if (open === cell) {
      closeSlotMenu()
      return
    }
    if (open && open.dataset.editStaffId !== cell.dataset.editStaffId) {
      if (open.dataset.editStart !== cell.dataset.editStart) {
        showEditHint(`入れ替えられるのは、同じ時刻（${open.dataset.editStart}）のマスどうしです`)
        return
      }
      closeSlotMenu()
      this.swap(open, cell)
      return
    }
    openSlotMenu(cell, { onSwap: () => this.select(cell) })
  }

  select(cell) {
    this.hideTimePanel()
    this.selected?.classList.remove("tap-swap-selected")
    this.selected = cell
    cell.classList.add("tap-swap-selected")

    const data = cell.dataset
    this.titleTarget.textContent = `${data.editStaffName}さん ${data.editRange} ${data.editPlace}`
    this.panelTarget.hidden = false
    this.keepVisible(cell)
  }

  // 選んだマス(と同じ時刻の行の入れ替えの相手)が、下の欄に隠れないようにする
  keepVisible(cell) {
    const panelTop = this.panelTarget.getBoundingClientRect().top
    const rect = cell.getBoundingClientRect()
    if (rect.bottom > panelTop - 8) window.scrollBy({ top: rect.bottom - panelTop + 24 })
  }

  pickTime(event) {
    const cell = event.currentTarget
    if (cell.closest(".is-viewing")) return
    const template = cell.querySelector("template.person-time-forms")
    if (!template || !this.hasTimePanelTarget) return
    this.cancel()
    this.timeTitleTarget.textContent = `${cell.dataset.editTime} から始まるコマの長さ`
    this.timeFormsTarget.replaceChildren(template.content.cloneNode(true))
    cell.classList.add("tap-swap-selected")
    this.timeCell = cell
    this.timePanelTarget.hidden = false
  }

  hideTimePanel() {
    this.timeCell?.classList.remove("tap-swap-selected")
    this.timeCell = null
    if (this.hasTimePanelTarget) this.timePanelTarget.hidden = true
  }

  cancel() {
    closeSlotMenu()
    this.selected?.classList.remove("tap-swap-selected")
    this.selected = null
    if (this.hasPanelTarget) this.panelTarget.hidden = true
    this.hideTimePanel()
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
