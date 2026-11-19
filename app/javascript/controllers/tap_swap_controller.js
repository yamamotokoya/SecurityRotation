import { Controller } from "@hotwired/stimulus"

// 場所ごとの時間割で、名札を1回押して選び、相手の名札を押すと、その時間の担当を入れ替える。
// 表の上の「この班の人」の名前を同じように選ぶと、2人の1日の担当を丸ごと入れ替える(確かめてから)。
// ドラッグは長い距離や細かい位置合わせが難しく、スマホでも
// 使いにくいので、押すだけで入れ替えられるようにする。
// 全グループの表を並べた画面では表ごとにこのコントローラーが付くので、
// 選んだものはモジュールの変数に持ち、別の表の相手とも入れ替えられるようにする。
let selected = null // { kind: "slot" | "staff", element }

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
    // 名札の中の ✎(例外配置のフォーム)を押したときは選ばない
    if (event.target.closest(".override-editor")) return
    this.pick("slot", event.currentTarget)
  }

  pickStaff(event) {
    this.pick("staff", event.currentTarget)
  }

  pick(kind, element) {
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
    if (!selected || selected.kind !== kind) {
      this.clear()
      selected = { kind, element }
      element.classList.add("tap-swap-selected")
      this.showGuide(kind === "slot" ? "入れ替える相手の名札を押してください" : "1日の担当を丸ごと入れ替える相手の名前を押してください")
      return
    }

    const source = selected.element
    this.clear()
    if (kind === "slot") {
      this.send(`/schedule_slots/${source.dataset.slotId}/swap`, { target_slot_id: element.dataset.slotId })
    } else {
      if (source === element) return
      const names = [source, element].map((el) => `${el.dataset.staffName || "この人"}さん`)
      if (!window.confirm(`${names.join("と")}の1日の担当を丸ごと入れ替えます。よろしいですか？\n（もう一度同じように入れ替えると元に戻ります）`)) return
      const groupId = this.groupIdOf(source)
      this.send(`/rotation_groups/${groupId}/swap_staff_schedules`, {
        staff_a_id: source.dataset.staffId,
        staff_b_id: element.dataset.staffId,
        target_group_id: this.groupIdOf(element)
      })
    }
  }

  groupIdOf(element) {
    return element.closest("[data-rotation-group-id]")?.dataset.rotationGroupId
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
    selected?.element.classList.remove("tap-swap-selected")
    selected = null
    document.querySelectorAll(".tap-swap-guide").forEach((el) => el.remove())
  }

  disconnect() {
    if (selected && this.element.contains(selected.element)) this.clear()
  }
}
