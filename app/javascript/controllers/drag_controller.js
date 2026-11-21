import { Controller } from "@hotwired/stimulus"
import Sortable from "sortablejs"

export default class extends Controller {
  // mode: "rotation"（自動配置画面：セッション上の割当を更新）
  //       "schedule_slot"（時間割マトリクス画面：ScheduleSlot同士を直接入れ替え）
  //       "assign_staff"（未配属の出勤メンバー欄：ドラッグ先のグループへ加入させる）
  //       "swap_staff"（場所ごとの時間割の上の「この班の人」の名前：2人のその日のローテを丸ごと入れ替え）
  static values = { mode: { type: String, default: "rotation" } }

  isViewing() {
    return Boolean(this.element.closest(".is-viewing"))
  }

  connect() {
    const groupName = this.element.dataset.dragGroup || "shared"

    // 未配属メンバー欄はここから他へ渡すだけで、他のリストからここへは
    // ドロップさせない。時間割マトリクスの各セルは、通常の入れ替え(同じ
    // グループ内)に加えて、未配属メンバー欄からのドロップ(グループへの
    // 追加)も受け付ける。「この班の人」の名前は名前どうしでのみ入れ替える。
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
      // 指で動かすとき、指の下に付いてくる名札の写しは body に置く(欄の枠や横スクロールの枠で切れたり、
      // 欄の CSS で形が崩れたりしないように)
      fallbackOnBody: true,
      // 時間割の「見る」状態(schedule_edit_controller.js)では動かさない。読んでいるときの長押しで
      // 入れ替わらないようにする。指のスクロールは止めない(preventOnFilter: false)
      // 名札の中の ✎(例外配置のフォーム)もつかまない(選択肢を選べるように)
      filter: (evt) => this.isViewing() || Boolean(evt.target?.closest?.(".override-editor")),
      preventOnFilter: false,

      onStart: (evt) => {
        this.startPointerTracking(evt.item)
      },

      onMove: (evt) => {
        // 時間割の表(名札・「この班の人」)では、名札を欄から欄へ動かさない。入れ替える相手は
        // 指(マウス)の下の名札だけで決める(表の並びがずれず、横に動かしても縦に動かしても同じに効く)
        if (this.pointerSwapSelector()) return false
        const related = evt.related
        const itemSelector = this.modeValue === "swap_staff" ? ".matrix-person" : "li[data-slot-id]"
        // 待機の欄(data-drag-swap="hover")には、動かしている名札を入れない。入れ替えか加わるかは
        // 指(マウス)の位置だけで決める(startPointerTracking)。名札を欄に入れると、元の欄が縮んで
        // 待機の欄が指の下へずれ、帯で離したつもりでも名札に重なって入れ替え(=待機の人が持ち場へ移る)
        // になることがあった
        if (this.isHoverList(evt.to)) return false
        if (related && related.matches(itemSelector) && related !== evt.dragged) {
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
        // 時間割の表: 離した場所(指・マウスの下)の名札と入れ替える
        const pointerTarget = this.pointerSwapSelector() ? this.pointerTargetAtDrop(evt) : null
        // 待機の欄へ落としたときは、離した場所に名札があるかどうかで入れ替え/加わるを決める。
        // 動かしている間に見せていたもの(名札の「ここで離すと入れ替え」／帯の「ここで離すと待機に加わります」)と
        // 同じになるよう、見せていた名札があればそれを使う
        const hoverList = this.pointerSwapSelector() ? null : this.hoverListAtDrop(evt)
        const hoverTarget = hoverList ? this.hoverTargetAtDrop(evt, hoverList) : null
        this.stopPointerTracking()

        document.querySelectorAll(".drop-target-highlight").forEach(el => {
          el.classList.remove("drop-target-highlight")
        })

        // 「この班の人」の名前をドラッグした場合：個々のコマではなく、
        // 2人のその日のローテーションを丸ごと入れ替える
        if (this.modeValue === "swap_staff") {
          const draggedStaffId = evt.item.dataset.staffId
          const targetItem = pointerTarget
          const targetStaffId = targetItem?.dataset.staffId
          this.targetSlotItem = null
          this.lastHighlighted = null

          // 名前の無いところへ落としたときは、元の場所へ戻す
          if (!targetStaffId) {
            this.putBack(evt)
            return
          }

          const csrfToken = document.querySelector('meta[name="csrf-token"]')?.content
          // 別のグループの表の名前に重ねたときは、そのグループの人と入れ替える
          const groupId = this.element.dataset.rotationGroupId
          const targetGroupId = targetItem.closest("[data-rotation-group-id]")?.dataset.rotationGroupId || groupId
          if (targetStaffId === draggedStaffId && targetGroupId === groupId) {
            this.putBack(evt)
            return
          }
          const names = [evt.item, targetItem].map((el) => `${el.dataset.staffName || "この人"}さん`)
          if (!window.confirm(`${names.join("と")}の1日の担当を丸ごと入れ替えます。よろしいですか？\n（もう一度同じように入れ替えると元に戻ります）`)) {
            window.location.reload()
            return
          }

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
                // 出勤の上限で止めたとき(plan_guide)は、読み直したあとの上の帯で案内するので alert は出さない
                if (!data.plan_guide) alert(data.message || "ローテーションへの追加に失敗しました。")
              }
            } catch (error) {
              console.error("Add staff error:", error)
              alert("ローテーションへの追加に失敗しました。")
            }
          }

          window.location.reload()
          return
        }

        const staffId = evt.item.dataset.staffId
        const slotId  = evt.item.dataset.slotId
        const fromId  = evt.from.dataset.dragId
        const toId    = (hoverList || evt.to).dataset.dragId

        // 時間割の表：指(マウス)の下の名札と入れ替える。名札の無いところで離したときは何もしない
        if (this.modeValue === "schedule_slot") {
          this.putBack(evt)
          this.targetSlotItem = null
          this.lastHighlighted = null
          if (!pointerTarget) return
          await this.sendSlotSwap(slotId, pointerTarget.dataset.slotId)
          return
        }

        let swappedItem = hoverList ? hoverTarget : this.targetSlotItem
        this.targetSlotItem = null
        this.lastHighlighted = null

        // 待機の欄で離したときは、名札はもとの欄に置いたまま(上の onMove)。同じ欄の中で離しただけなら何もしない
        if (hoverList) {
          this.putBack(evt)
          if (hoverList === evt.from && !swappedItem) return
        }

        // 💡 補正: ドロップ先の枠内に他の要素があれば自動的に交換対象として検出
        // (班の待機メンバーの欄は人数を増やせるよう、名札に重ねたときだけ入れ替える)
        if (!swappedItem && !hoverList && evt.to && evt.to.dataset.dragSwap !== "hover") {
          const otherItems = evt.to.querySelectorAll("li[data-slot-id]")
          otherItems.forEach(el => {
            if (el !== evt.item) {
              swappedItem = el
            }
          })
        }

        if (!hoverList && evt.from === evt.to && !swappedItem) return

        let targetSlotId = null
        if (swappedItem) {
          targetSlotId = swappedItem.dataset.slotId
        }

        this.updateItemStyles(evt.item, toId)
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

    // 「この班の人」の欄では、名前(.matrix-person)だけを動かす
    if (this.modeValue === "swap_staff") {
      sortableOptions.draggable = ".matrix-person"
    }

    this.sortable = new Sortable(this.element, sortableOptions)

    this.checkNgPairsAllPosts()
  }

  disconnect() {
    this.stopPointerTracking()
    if (this.sortable) {
      this.sortable.destroy()
    }
  }

  // 時間割の表で、入れ替える相手になる名札(指・マウスの下で探す)。ほかの画面では null
  pointerSwapSelector() {
    if (this.modeValue === "schedule_slot") return 'ul[data-drag-mode-value="schedule_slot"] > li[data-slot-id]'
    if (this.modeValue === "swap_staff") return 'ul[data-drag-mode-value="swap_staff"] > li.matrix-person'
    return null
  }

  // 点の下にある、入れ替える相手の名札(動かしている名札・指の下の写しは除く)
  pointerTargetAt(point) {
    const selector = this.pointerSwapSelector()
    if (!selector || !point) return null
    const target = document.elementFromPoint(point.x, point.y)?.closest(selector)
    if (!target || target === this.draggedItem || target.classList.contains("sortable-fallback")) return null
    if (target.closest(".is-viewing")) return null
    return target
  }

  // 離した点。指を離したときの位置(取れなければ、動かしている間に覚えた最後の位置)
  dropPoint(evt) {
    const oe = evt.originalEvent
    const p = oe?.changedTouches?.[0] || oe
    if (p && typeof p.clientX === "number" && !(p.clientX === 0 && p.clientY === 0)) return { x: p.clientX, y: p.clientY }
    return this.lastPoint
  }

  pointerTargetAtDrop(evt) {
    const target = this.pointerTargetAt(this.dropPoint(evt))
    return target && target !== evt.item ? target : null
  }

  // 待機の欄で離したときの入れ替えの相手。動かしている間に「ここで離すと入れ替え」を見せていた名札があればそれ、
  // 帯(「ここで離すと待機に加わります」)を見せていたなら null(加わる)。どちらも見せていないときだけ、離した点で探す
  hoverTargetAtDrop(evt, list) {
    if (this.hoverShown !== undefined && this.hoverShownList === list) {
      return this.hoverShown && list.contains(this.hoverShown) && this.hoverShown !== evt.item ? this.hoverShown : null
    }
    return this.itemAtDropPoint(evt, list)
  }

  // 自動配置の待機の欄(指・マウスの下)。帯や名札の間の空いたところも欄に入る
  hoverListAt(point) {
    if (!point) return null
    return document.elementFromPoint(point.x, point.y)?.closest('ul[data-drag-swap="hover"]:not([data-drag-mode-value])') || null
  }

  hoverListAtDrop(evt) {
    return this.hoverListAt(this.dropPoint(evt))
  }

  // 動かした名札を、つかむ前の欄・位置へ戻す
  putBack(evt) {
    const ref = evt.from.children[evt.oldIndex] || null
    if (ref !== evt.item) evt.from.insertBefore(evt.item, ref)
  }

  async sendSlotSwap(slotId, targetSlotId) {
    const csrfToken = document.querySelector('meta[name="csrf-token"]')?.content
    try {
      const response = await fetch(`/schedule_slots/${slotId}/swap`, {
        method: "PATCH",
        headers: { "Content-Type": "application/json", "X-CSRF-Token": csrfToken },
        body: JSON.stringify({ target_slot_id: targetSlotId })
      })
      if (!response.ok) {
        const data = await response.json().catch(() => ({}))
        alert(data.message || "配置の入れ替えに失敗しました。")
      }
    } catch (error) {
      console.error("Schedule slot swap error:", error)
      alert("配置の入れ替えに失敗しました。")
    }
    window.location.reload()
  }

  isHoverList(list) {
    return list?.dataset?.dragSwap === "hover"
  }

  // ドラッグ中の指(マウス)の位置を覚えておき、待機の欄・時間割の表では名札の上にいるときだけ強調する。
  // 動かしている名札は待機の欄・時間割の表の欄へは入れない(onMove)ので、ほかの名札の並びはずれない
  startPointerTracking(item) {
    this.stopPointerTracking()
    this.draggedItem = item
    this.lastPoint = null
    this.hoverShown = undefined
    this.hoverShownList = null
    this.pointerHandler = (e) => {
      const p = e.touches?.[0] || e.changedTouches?.[0] || e
      if (typeof p.clientX !== "number" || (p.clientX === 0 && p.clientY === 0)) return
      this.lastPoint = { x: p.clientX, y: p.clientY }
      // Sortable が名札を欄へ移したあとで確かめる(Sortable は dragover の伝わりを止めるので、
      // 受け取りは capture で行い、確かめるのは少し後にする)
      if (this.pointerTimer) return
      this.pointerTimer = setTimeout(() => {
        this.pointerTimer = null
        this.refreshHoverHighlight()
      }, 0)
    }
    for (const type of ["dragover", "mousemove", "pointermove", "touchmove"]) {
      window.addEventListener(type, this.pointerHandler, { passive: true, capture: true })
    }
  }

  stopPointerTracking() {
    if (this.pointerHandler) {
      for (const type of ["dragover", "mousemove", "pointermove", "touchmove"]) {
        window.removeEventListener(type, this.pointerHandler, { capture: true })
      }
    }
    if (this.pointerTimer) clearTimeout(this.pointerTimer)
    this.pointerTimer = null
    document.querySelectorAll(".is-drop-add").forEach(el => el.classList.remove("is-drop-add"))
    this.pointerHandler = null
    this.draggedItem = null
  }

  refreshHoverHighlight() {
    // 時間割の表: 指(マウス)の下の名札を強調する
    if (this.pointerSwapSelector()) {
      const target = this.pointerTargetAt(this.lastPoint)
      if (this.lastHighlighted && this.lastHighlighted !== target) this.lastHighlighted.classList.remove("drop-target-highlight")
      if (target) target.classList.add("drop-target-highlight")
      this.lastHighlighted = target
      return
    }
    const list = this.hoverListAt(this.lastPoint)
    document.querySelectorAll(".is-drop-add").forEach(el => {
      if (el !== list) el.classList.remove("is-drop-add")
    })
    if (!this.isHoverList(list)) {
      this.hoverShown = undefined
      this.hoverShownList = null
      // 待機の欄から出たら、そこで付けた強調を消す(配置場所の欄の強調は onMove に任せる)
      if (this.lastHighlighted && this.isHoverList(this.lastHighlighted.parentNode)) {
        this.lastHighlighted.classList.remove("drop-target-highlight")
        this.lastHighlighted = null
      }
      return
    }
    const target = this.lastPoint ? this.itemAt(list, this.lastPoint) : null
    if (this.lastHighlighted && this.lastHighlighted !== target) {
      this.lastHighlighted.classList.remove("drop-target-highlight")
    }
    if (target) target.classList.add("drop-target-highlight")
    this.lastHighlighted = target
    this.targetSlotItem = null
    this.hoverShown = target
    this.hoverShownList = list
    list.classList.toggle("is-drop-add", !target)
  }

  // 欄の中で、点が真ん中あたりにはっきり乗っている名札(動かしている名札は除く)。
  // 名札の端に少しかかった程度では入れ替えにしない(上下は高さの4分の1ずつ、左右は12pxずつ内側)
  itemAt(list, point) {
    return Array.from(list.querySelectorAll("li[data-slot-id]")).find(el => {
      // 指で動かすとき、指の下についてくる写しも同じ欄に入っているので除く
      if (el === this.draggedItem || el.classList.contains("sortable-fallback")) return false
      const r = el.getBoundingClientRect()
      if (r.width === 0 || r.height === 0) return false
      const insetY = r.height / 4
      const insetX = Math.min(12, r.width / 4)
      return point.x >= r.left + insetX && point.x <= r.right - insetX &&
             point.y >= r.top + insetY && point.y <= r.bottom - insetY
    }) || null
  }

  // 離した場所の名札(動かしている名札は待機の欄に入れないので、並びはドラッグ中と同じ)
  itemAtDropPoint(evt, list) {
    return this.itemAt(list, this.dropPoint(evt))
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
