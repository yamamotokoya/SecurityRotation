import { Controller } from "@hotwired/stimulus"
import { openSlotMenu, closeSlotMenu } from "controllers/slot_menu"

// 場所ごとの時間割で、名札を押すと小さな選択(slot_menu.js)が出る: ほかの人と入れ替える・休憩にする・
// 必要な時間の配置場所に回す・元に戻す。「ほかの人と入れ替える」を選ぶと名札が選んだ状態になり、
// 相手の名札を押すと、その時間の担当を入れ替える(コマの名札どうしだけ。ドラッグでも入れ替えられる)。
// ドラッグは長い距離や細かい位置合わせが難しく、スマホでも
// 使いにくいので、押すだけで入れ替えられるようにする。
// 全グループの表を並べた画面では表ごとにこのコントローラーが付くので、
// 選んだものはモジュールの変数に持ち、別の表の相手とも入れ替えられるようにする。
let selected = null // { element }

// 「見る」状態で名札・マスを押したときの案内(画面の下に少しの間だけ出す)。人ごとの表(person_edit_controller.js)でも使う
let hintTimer = null
export function showEditHint(message = "配置を変えたり入れ替えたりするには［編集する］を押してください") {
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
    selected = { element }
    element.classList.add("tap-swap-selected")
    this.showGuide("入れ替える相手の名札を押してください")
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
