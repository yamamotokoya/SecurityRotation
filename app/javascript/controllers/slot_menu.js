// 時間割の［編集する］で名札(マス)を押したときに出す、小さな選択(ScheduleOverride・SlotChangesHelper の先頭)。
// 画面の下に1つだけ出す(スマホで指が届くところ)。選べるのは:
//   - ほかの人と入れ替える … 押すと、その名札を選んだ状態にし、相手の名札を押すと入れ替わる(onSwap)
//   - 休憩にする           … 今が休憩・待機のマスには出さない
//   - 「◯◯」に回す         … その時刻に必要な時間が重なる配置場所だけ(data-choices)
//   - 元に戻す             … 変えてあるマスだけ(data-changed="1")
//   - やめる
// 休憩・配置場所・元に戻すは PATCH /schedule_slots/:id/change で送り、画面を読み直す
let panel = null

export function closeSlotMenu() {
  panel?.remove()
  panel = null
  document.querySelectorAll(".slot-menu-open").forEach((el) => el.classList.remove("slot-menu-open"))
}

function button(label, className, onClick) {
  const el = document.createElement("button")
  el.type = "button"
  el.className = `btn btn-sm ${className}`
  el.textContent = label
  el.addEventListener("click", onClick)
  return el
}

async function sendChange(url, to) {
  closeSlotMenu()
  const csrfToken = document.querySelector('meta[name="csrf-token"]')?.content
  try {
    const response = await fetch(url, {
      method: "PATCH",
      headers: { "Content-Type": "application/json", "X-CSRF-Token": csrfToken },
      body: JSON.stringify({ to })
    })
    if (!response.ok) {
      const data = await response.json().catch(() => ({}))
      alert(data.message || "変えられませんでした。")
      return
    }
    window.location.reload()
  } catch (error) {
    console.error("Slot change error:", error)
    alert("変えられませんでした。")
  }
}

// element: 押した名札(マス)。data-menu-title・data-change-url・data-choices・data-changed・data-off を読む
export function openSlotMenu(element, { onSwap }) {
  closeSlotMenu()
  const data = element.dataset
  element.classList.add("slot-menu-open")

  panel = document.createElement("div")
  panel.className = "person-edit-panel slot-menu no-print"
  panel.setAttribute("role", "dialog")
  panel.setAttribute("aria-label", "このコマを変える")

  const title = document.createElement("p")
  title.className = "person-edit-title"
  title.textContent = data.menuTitle || ""
  panel.appendChild(title)

  const actions = document.createElement("div")
  actions.className = "slot-menu-actions"
  actions.appendChild(button("ほかの人と入れ替える", "btn-navy", () => { closeSlotMenu(); onSwap() }))
  if (data.off !== "1") actions.appendChild(button("休憩にする", "btn-outline", () => sendChange(data.changeUrl, "rest")))
  JSON.parse(data.choices || "[]").forEach(([id, name]) => {
    actions.appendChild(button(`「${name}」に回す`, "btn-outline", () => sendChange(data.changeUrl, String(id))))
  })
  if (data.changed === "1") actions.appendChild(button("元に戻す", "btn-outline", () => sendChange(data.changeUrl, "reset")))
  panel.appendChild(actions)

  const note = document.createElement("p")
  note.className = "person-edit-hint"
  note.textContent = "入れ替えるときは、このまま相手の名札を押しても入れ替わります。休憩にしたり回したりしたあと、元の配置場所は空けたままになります。作り直しても残ります。"
  panel.appendChild(note)

  const close = document.createElement("div")
  close.className = "person-edit-actions"
  close.appendChild(button("やめる", "btn-outline", closeSlotMenu))
  panel.appendChild(close)

  document.body.appendChild(panel)
}
