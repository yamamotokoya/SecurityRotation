import { Controller } from "@hotwired/stimulus"
import Sortable from "sortablejs"

export default class extends Controller {
  connect() {
    const groupName = this.element.dataset.dragGroup || "shared"

    this.sortable = new Sortable(this.element, {
      group: {
        name: groupName,
        pull: true,
        put: true
      },
      animation: 150,
      ghostClass: "sortable-ghost",
      chosenClass: "sortable-chosen",

      // ドラッグ中に他のカードの上に重なった時のイベント
      onMove: (evt) => {
        const related = evt.related
        
        // 重なっている相手が名前カード（li[data-slot-id]）で、自分自身でない場合
        if (related && related.matches("li[data-slot-id]") && related !== evt.dragged) {
          if (this.lastHighlighted && this.lastHighlighted !== related) {
            this.lastHighlighted.classList.remove("drop-target-highlight")
          }
          related.classList.add("drop-target-highlight")
          this.lastHighlighted = related
          this.targetSlotItem = related // ピンポイントの交換対象として記録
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
        // ハイライト用クラスを全解除
        document.querySelectorAll(".drop-target-highlight").forEach(el => {
          el.classList.remove("drop-target-highlight")
        })

        const staffId = evt.item.dataset.staffId
        const slotId  = evt.item.dataset.slotId
        const fromId  = evt.from.dataset.dragId
        const toId    = evt.to.dataset.dragId

        // ピンポイントで重なっていた交換対象カードを取得
        const swappedItem = this.targetSlotItem
        this.targetSlotItem = null
        this.lastHighlighted = null

        // 移動しておらず、かつ重なった相手もいない場合はスキップ
        if (evt.from === evt.to && !swappedItem) return

        let targetSlotId = null

        // 重なった相手がいる場合：ピンポイントで画面上の位置を交換（スワップ）
        if (swappedItem) {
          targetSlotId = swappedItem.dataset.slotId
          evt.from.appendChild(swappedItem) // 相手カードをドラッグ元の枠へ移動
        }

        // 見た目のデザイン（配置用の白・実線 ⇔ 待機用のグレー・点線）を移動先に合わせて更新
        this.updateItemStyles(evt.item, toId)
        if (swappedItem) {
          this.updateItemStyles(swappedItem, fromId)
        }

        // NGペア警告の再計算
        this.checkNgPairsAllPosts()

        const csrfToken = document.querySelector('meta[name="csrf-token"]')?.content

        try {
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
              to_id: toId
            })
          })

          if (!response.ok) {
            throw new Error("更新失敗")
          }
        } catch (error) {
          console.error("Rotation update error:", error)
          alert("配置の移動に失敗しました。画面を再読み込みします。")
          window.location.reload()
        }
      }
    })

    this.checkNgPairsAllPosts()
  }

  disconnect() {
    if (this.sortable) {
      this.sortable.destroy()
    }
  }

  // 移動場所（配置場所 or 待機枠）に応じてカードのデザインを動的に更新
  updateItemStyles(el, postId) {
    if (!el) return
    if (postId === "unassigned" || !postId) {
      // 待機・休憩枠（点線枠・薄グレー背景）
      el.style.border = "1px dashed #adb5bd"
      el.style.backgroundColor = "#f1f3f5"
    } else {
      // 配置場所（実線枠・白背景）
      el.style.border = "1px solid #ccc"
      el.style.backgroundColor = "#ffffff"
    }
  }

  checkNgPairsAllPosts() {
    const board = document.getElementById("rotation-board")
    if (!board) return

    const ngPairs = JSON.parse(board.dataset.ngPairs || "[]")
    const postLists = document.querySelectorAll("ul[data-controller~='drag']")

    postLists.forEach((ul) => {
      const postId = ul.dataset.dragId
      if (postId === "unassigned") return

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
            conflictingDetails.push(`${staffA.name} ❌ ${staffB.name}${reasonStr}`)
          }
        }
      }

      if (card && alertBanner && reasonDetails) {
        if (hasNgPair) {
          card.style.border = "2px solid #dc3545"
          card.style.backgroundColor = "#fff5f5"
          alertBanner.style.display = "block"
          const uniqueDetails = [...new Set(conflictingDetails)]
          reasonDetails.innerText = uniqueDetails.join(' / ')
        } else {
          card.style.border = ""
          card.style.backgroundColor = "#ffffff"
          alertBanner.style.display = "none"
          reasonDetails.innerText = ""
        }
      }
    })
  }
}