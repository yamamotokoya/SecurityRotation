import { Controller } from "@hotwired/stimulus"
import Sortable from "sortablejs"

export default class extends Controller {
  // mode: "rotation"（自動配置画面：セッション上の割当を更新）
  //       "schedule_slot"（時間割マトリクス画面：ScheduleSlot同士を直接入れ替え）
  //       "assign_staff"（未配属の出勤メンバー欄：ドラッグ先のグループへ加入させる）
  //       "swap_staff"（時間割マトリクスの列見出し：2人のその日のローテを丸ごと入れ替え）
  static values = { mode: { type: String, default: "rotation" } }

  connect() {
    const groupName = this.element.dataset.dragGroup || "shared"

    // 未配属メンバー欄はここから他へ渡すだけで、他のリストからここへは
    // ドロップさせない。時間割マトリクスの各セルは、通常の入れ替え(同じ
    // グループ内)に加えて、未配属メンバー欄からのドロップ(グループへの
    // 追加)も受け付ける。列見出し(スタッフ名)は見出し同士でのみ入れ替える。
    let groupConfig
    if (this.modeValue === "assign_staff") {
      groupConfig = { name: groupName, pull: true, put: false }
    } else if (this.modeValue === "schedule_slot") {
      groupConfig = { name: groupName, pull: true, put: [groupName, "unassigned-staff-pool"] }
    } else {
      groupConfig = { name: groupName, pull: true, put: true }
    }

    const sortableOptions = {
      group: groupConfig,
      animation: 150,
      // スマホでは、触れてすぐドラッグにすると縦・横のスクロールができなくなる。
      // 指では少し長押ししたときだけドラッグにし、さっと動かしたときはスクロールにする(マウスは今までどおり)
      delay: 300,
      delayOnTouchOnly: true,
      touchStartThreshold: 6,
      ghostClass: "sortable-ghost",
      chosenClass: "sortable-chosen",

      onMove: (evt, originalEvent) => {
        const related = evt.related
        const itemSelector = this.modeValue === "swap_staff" ? "th[data-staff-id]" : "li[data-slot-id]"
        // 班の待機メンバーの欄では、ポインターが名札の上にあるときだけ入れ替える
        // (名札の下の空いたところでも、最後の名札が related になるため)
        let onItem = true
        if (evt.to?.dataset.dragSwap === "hover" && originalEvent && related) {
          const rect = related.getBoundingClientRect()
          onItem = originalEvent.clientY >= rect.top && originalEvent.clientY <= rect.bottom
        }
        if (related && onItem && related.matches(itemSelector) && related !== evt.dragged) {
          if (this.lastHighlighted && this.lastHighlighted !== related) {
            this.lastHighlighted.classList.remove("drop-target-highlight")
          }
          related.classList.add("drop-target-highlight")
          this.lastHighlighted = related
          this.targetSlotItem = related
        } else {
          if (this.lastHighlighted) {
            this.lastHighlighted.classList.remove("drop-target-highlight")
            this.lastHighlighted = null
          }
          this.targetSlotItem = null
        }
        return true
      },

      onEnd: async (evt) => {
        document.querySelectorAll(".drop-target-highlight").forEach(el => {
          el.classList.remove("drop-target-highlight")
        })

        // 列見出し(スタッフ名)をドラッグした場合：個々のコマではなく、
        // 2人のその日のローテーションを丸ごと入れ替える
        if (this.modeValue === "swap_staff") {
          const draggedStaffId = evt.item.dataset.staffId
          const targetItem = this.targetSlotItem
          const targetStaffId = targetItem?.dataset.staffId
          this.targetSlotItem = null
          this.lastHighlighted = null

          if (!targetStaffId) return

          const csrfToken = document.querySelector('meta[name="csrf-token"]')?.content
          // 別のグループの表の名前に重ねたときは、そのグループの人と入れ替える
          const groupId = this.element.dataset.rotationGroupId
          const targetGroupId = targetItem.closest("[data-rotation-group-id]")?.dataset.rotationGroupId || groupId
          if (targetStaffId === draggedStaffId && targetGroupId === groupId) return

          try {
            const response = await fetch(`/rotation_groups/${groupId}/swap_staff_schedules`, {
              method: "PATCH",
              headers: {
                "Content-Type": "application/json",
                "X-CSRF-Token": csrfToken
              },
              body: JSON.stringify({ staff_a_id: draggedStaffId, staff_b_id: targetStaffId, target_group_id: targetGroupId })
            })

            if (!response.ok) {
              const data = await response.json().catch(() => ({}))
              alert(data.message || "ローテーションの入れ替えに失敗しました。")
            }
          } catch (error) {
            console.error("Swap staff schedules error:", error)
            alert("ローテーションの入れ替えに失敗しました。")
          }

          window.location.reload()
          return
        }

        // 未配属メンバー欄からグループの時間割マトリクスへドロップした場合：
        // スワップではなく「このグループに加入させる」動作にする
        if (this.modeValue === "assign_staff") {
          if (evt.from === evt.to) return // 未配属欄の中で並べ替えただけ

          const staffId = evt.item.dataset.staffId
          const targetGroupId = evt.to.dataset.rotationGroupId
          const csrfToken = document.querySelector('meta[name="csrf-token"]')?.content

          if (targetGroupId) {
            try {
              const response = await fetch(`/rotation_groups/${targetGroupId}/add_staff`, {
                method: "POST",
                headers: {
                  "Content-Type": "application/json",
                  "X-CSRF-Token": csrfToken
                },
                body: JSON.stringify({ staff_id: staffId })
              })

              if (!response.ok) {
                const data = await response.json().catch(() => ({}))
                alert(data.message || "班への追加に失敗しました。")
              }
            } catch (error) {
              console.error("Add staff error:", error)
              alert("班への追加に失敗しました。")
            }
          }

          window.location.reload()
          return
        }

        const staffId = evt.item.dataset.staffId
        const slotId  = evt.item.dataset.slotId
        const fromId  = evt.from.dataset.dragId
        const toId    = evt.to.dataset.dragId

        let swappedItem = this.targetSlotItem
        this.targetSlotItem = null
        this.lastHighlighted = null

        // 💡 補正: ドロップ先の枠内に他の要素があれば自動的に交換対象として検出
        // (班の待機メンバーの欄は人数を増やせるよう、名札に重ねたときだけ入れ替える)
        if (!swappedItem && evt.to && evt.to.dataset.dragSwap !== "hover") {
          const otherItems = evt.to.querySelectorAll("li[data-slot-id]")
          otherItems.forEach(el => {
            if (el !== evt.item) {
              swappedItem = el
            }
          })
        }

        if (evt.from === evt.to && !swappedItem) return

        let targetSlotId = null
        if (swappedItem) {
          targetSlotId = swappedItem.dataset.slotId
        }

        this.updateItemStyles(evt.item, toId)
        this.checkNgPairsAllPosts()

        const csrfToken = document.querySelector('meta[name="csrf-token"]')?.content

        try {
          if (this.modeValue === "schedule_slot") {
            // 時間割マトリクス画面：交代先が無い場合は何もしない（時間割は常に全枠が埋まっている想定）
            if (!swappedItem) return

            const response = await fetch(`/schedule_slots/${slotId}/swap`, {
              method: "PATCH",
              headers: {
                "Content-Type": "application/json",
                "X-CSRF-Token": csrfToken
              },
              body: JSON.stringify({ target_slot_id: targetSlotId })
            })

            if (!response.ok) {
              const data = await response.json().catch(() => ({}))
              alert(data.message || "配置の入れ替えに失敗しました。")
              window.location.reload()
              return
            }

            window.location.reload()
            return
          }

          const response = await fetch("/rotation", {
            method: "PATCH",
            headers: {
              "Content-Type": "application/json",
              "X-CSRF-Token": csrfToken
            },
            body: JSON.stringify({
              slot_id: slotId,
              target_slot_id: targetSlotId,
              staff_id: staffId,
              from_id: fromId,
              to_id: toId,
              cascade: true
            })
          })

          if (!response.ok) {
            throw new Error("更新失敗")
          }

          // 連動結果を正しく反映するためにリロード同期
          window.location.reload()

        } catch (error) {
          console.error("Rotation update error:", error)
          alert("配置の入れ替えに失敗しました。")
          window.location.reload()
        }
      }
    }

    // 列見出し(スタッフ名)の並び替えは、Sortableの通常の要素すべてではなく
    // th.staff-header だけを対象にする（左端の「時間」見出しは動かさない）
    if (this.modeValue === "swap_staff") {
      sortableOptions.draggable = ".staff-header"
    }

    this.sortable = new Sortable(this.element, sortableOptions)

    this.checkNgPairsAllPosts()
  }

  disconnect() {
    if (this.sortable) {
      this.sortable.destroy()
    }
  }

  // 動かした名札の見た目を、落とした先に合わせる(待機は点線の名札)。色は CSS 側で決める
  updateItemStyles(el, postId) {
    if (!el) return
    const isStandby = postId === "unassigned" || !postId || postId.startsWith("standby:")
    el.classList.toggle("slot-item-rest", isStandby)
  }

  checkNgPairsAllPosts() {
    const postLists = document.querySelectorAll("ul[data-controller~='drag']")

    postLists.forEach((ul) => {
      const postId = ul.dataset.dragId
      // 待機の人どうしは同じ持ち場に立たないので、NGペアの確認はしない
      if (postId === "unassigned" || postId === "unassigned-pool" || postId?.startsWith("standby:")) return

      // 全グループの時間割を1画面に並べる場合、盤面(data-ng-pairs)がグループごとに
      // 複数存在するため、固定IDではなく各リストの直近の盤面から取得する
      const board = ul.closest("[data-ng-pairs]")
      if (!board) return
      const ngPairs = JSON.parse(board.dataset.ngPairs || "[]")

      const card = ul.closest("[data-post-card]")
      const alertBanner = card?.querySelector(".ng-alert-banner")
      const reasonDetails = card?.querySelector(".ng-reason-details")

      const staffEls = ul.querySelectorAll("li[data-staff-id]")
      const currentStaffs = Array.from(staffEls).map(el => {
        const nameEl = el.querySelector('strong') || el
        return {
          id: parseInt(el.dataset.staffId, 10),
          name: nameEl.innerText.trim()
        }
      })

      let hasNgPair = false
      let conflictingDetails = []

      for (let i = 0; i < currentStaffs.length; i++) {
        for (let j = i + 1; j < currentStaffs.length; j++) {
          const staffA = currentStaffs[i]
          const staffB = currentStaffs[j]

          const ngConfig = ngPairs.find(p => 
            (p.a === staffA.id && p.b === staffB.id) || 
            (p.a === staffB.id && p.b === staffA.id)
          )

          if (ngConfig) {
            hasNgPair = true
            const reasonStr = ngConfig.reason ? `（${ngConfig.reason}）` : ''
            conflictingDetails.push(`${staffA.name} と ${staffB.name}${reasonStr}`)
          }
        }
      }

      if (card && alertBanner && reasonDetails) {
        // 枠と背景の色は CSS の .is-ng で付ける(セルの色分けを上書きしないよう、style は触らない)
        card.classList.toggle("is-ng", hasNgPair)
        if (hasNgPair) {
          alertBanner.style.display = "block"
          const uniqueDetails = [...new Set(conflictingDetails)]
          reasonDetails.innerText = uniqueDetails.join(' / ')
        } else {
          alertBanner.style.display = "none"
          reasonDetails.innerText = ""
        }
      }
    })
  }
}
