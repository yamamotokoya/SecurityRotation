import { Controller } from "@hotwired/stimulus"
import { openSlotMenu, closeSlotMenu } from "controllers/slot_menu"

// 場所ごとの時間割で、名札を押すと小さな選択(slot_menu.js)が出る: ほかの人と入れ替える・休憩にする・
// 必要な時間の配置場所に回す・元に戻す。「ほかの人と入れ替える」を選ぶと名札が選んだ状態になり、
// 相手の名札を押すと、その時間の担当を入れ替える(コマの名札どうしだけ。ドラッグでも入れ替えられる)。
// ドラッグは長い距離や細かい位置合わせが難しく、スマホでも
// 使いにくいので、押すだけで入れ替えられるようにする。
// 名前(場所ごとの表の「このローテーションの人」・人ごとの表の列の見出し)を2人押すと、2人の1日の担当を丸ごと入れ替える
// (確かめてから。ローテーションをまたいでもよい。RotationGroupsController#swap_staff_schedules)。名前を押したときは
// マスの選択は出さない。名札と名前は混ぜない(名札を選んでいるときに名前を押すと、名前を選び直す)。
// 全グループの表を並べた画面では表ごとにこのコントローラーが付くので、
// 選んだものはモジュールの変数に持ち、別の表の相手とも入れ替えられるようにする。
let selected = null // { kind: "slot" | "staff", element }

// 名前を選んでいれば、その選びをやめる(人ごとの表でマスを押したとき。名前とマスを混ぜない)
export function clearStaffPick() {
  if (selected?.kind !== "staff") return
  selected.element.classList.remove("tap-swap-selected")
  selected = null
  document.querySelectorAll(".tap-swap-guide").forEach((el) => el.remove())
}

// 2人の1日を丸ごと入れ替える(名前を押す・名前のドラッグ。人ごとの表の列の見出しも)。確かめてから送り、読み直す
export async function swapStaffDays(source, target) {
  const groupOf = (el) => el.closest("[data-rotation-group-id]")?.dataset.rotationGroupId || el.dataset.rotationGroupId
  const groupId = source.dataset.rotationGroupId || groupOf(source)
  const targetGroupId = target.dataset.rotationGroupId || groupOf(target)
  if (source.dataset.staffId === target.dataset.staffId && groupId === targetGroupId) return
  const names = [source, target].map((el) => `${el.dataset.staffName || "この人"}さん`)
  if (!window.confirm(`${names.join("と")}の1日の担当を丸ごと入れ替えます。よろしいですか？\n（もう一度同じように入れ替えると元に戻ります）`)) return
  const csrfToken = document.querySelector('meta[name="csrf-token"]')?.content
  try {
    const response = await fetch(`/rotation_groups/${groupId}/swap_staff_schedules`, {
      method: "PATCH",
      headers: { "Content-Type": "application/json", "X-CSRF-Token": csrfToken },
      body: JSON.stringify({ staff_a_id: source.dataset.staffId, staff_b_id: target.dataset.staffId, target_group_id: targetGroupId })
    })
    if (!response.ok) {
      const data = await response.json().catch(() => ({}))
      alert(data.message || "1日の担当の入れ替えに失敗しました。")
      return
    }
    window.location.reload()
  } catch (error) {
    console.error("Swap staff schedules error:", error)
    alert("1日の担当の入れ替えに失敗しました。")
  }
}

// 「見る」状態で名札・マスを押したときの案内(画面の下に少しの間だけ出す)。人ごとの表(person_edit_controller.js)でも使う。
// 済んだ日(data-closed-day。RotationGroupsHelper#schedule_page_attributes)は［編集する］が無いので、見るだけと伝える
let hintTimer = null
export function showEditHint(message) {
  if (!message) {
    message = document.querySelector("[data-closed-day]") ? "済んだ日は見るだけです" : "配置を変えたり入れ替えたりするには［編集する］を押してください"
  }
  document.querySelectorAll(".edit-hint-toast").forEach((el) => el.remove())
  const toast = document.createElement("div")
  toast.className = "tap-swap-guide edit-hint-toast"
  toast.setAttribute("role", "status")
  toast.textContent = message
  document.body.appendChild(toast)
  window.clearTimeout(hintTimer)
  hintTimer = window.setTimeout(() => toast.remove(), 2500)
}

export default class extends Controller {
  pickSlot(event) {
    const element = event.currentTarget
    // 時間割の「見る」状態(schedule_edit_controller.js)では選ばない。読んでいるときに触れても入れ替わらない。
    // 押しても何も起きないと迷うので、［編集する］を押すよう短く案内する
    if (element.closest(".is-viewing")) {
      showEditHint()
      return
    }
    // 「見る」に戻したときに選びかけが外れていたら、選んでいないことにする
    if (selected && !selected.element.classList.contains("tap-swap-selected")) selected = null
    // 名前を選んでいるときに名札を押したら、名前の選びはやめて名札として扱う
    if (selected?.kind === "staff") this.clear()
    if (selected?.element === element) {
      this.clear()
      return
    }
    if (!selected) {
      // 選択を開いたまま相手の名札を押したときも、そのまま入れ替える(前と同じく「2つ押すだけ」で入れ替わる。2026-11-27)
      const open = document.querySelector("li.slot-menu-open[data-slot-id]")
      if (open === element) {
        closeSlotMenu()
        return
      }
      if (open) {
        closeSlotMenu()
        this.send(`/schedule_slots/${open.dataset.slotId}/swap`, { target_slot_id: element.dataset.slotId })
        return
      }
      openSlotMenu(element, { onSwap: () => this.select(element) })
      return
    }

    const source = selected.element
    this.clear()
    this.send(`/schedule_slots/${source.dataset.slotId}/swap`, { target_slot_id: element.dataset.slotId })
  }

  select(element) {
    this.clear()
    selected = { kind: "slot", element }
    element.classList.add("tap-swap-selected")
    this.showGuide("入れ替える相手の名札を押してください")
  }

  // 名前を押す: 1人目を選び、2人目で確かめてから2人の1日を丸ごと入れ替える
  pickStaff(event) {
    const element = event.currentTarget
    if (element.closest(".is-viewing")) {
      showEditHint()
      return
    }
    if (selected && !selected.element.classList.contains("tap-swap-selected")) selected = null
    if (selected?.element === element) {
      this.clear()
      return
    }
    if (selected?.kind !== "staff") {
      this.clear()
      selected = { kind: "staff", element }
      element.classList.add("tap-swap-selected")
      this.showGuide("1日の担当を丸ごと入れ替える相手の名前を押してください")
      return
    }
    const source = selected.element
    this.clear()
    swapStaffDays(source, element)
  }

  async send(url, body) {
    const csrfToken = document.querySelector('meta[name="csrf-token"]')?.content
    try {
      const response = await fetch(url, {
        method: "PATCH",
        headers: { "Content-Type": "application/json", "X-CSRF-Token": csrfToken },
        body: JSON.stringify(body)
      })
      if (!response.ok) {
        const data = await response.json().catch(() => ({}))
        alert(data.message || "入れ替えに失敗しました。")
        return
      }
      window.location.reload()
    } catch (error) {
      console.error("Tap swap error:", error)
      alert("入れ替えに失敗しました。")
    }
  }

  showGuide(message) {
    const guide = document.createElement("div")
    guide.className = "tap-swap-guide"
    guide.setAttribute("role", "status")
    guide.textContent = `${message}（もう一度押すと取り消し）`
    document.body.appendChild(guide)
  }

  clear() {
    closeSlotMenu()
    selected?.element.classList.remove("tap-swap-selected")
    selected = null
    document.querySelectorAll(".tap-swap-guide").forEach((el) => el.remove())
  }

  disconnect() {
    if (selected && this.element.contains(selected.element)) this.clear()
  }
}
