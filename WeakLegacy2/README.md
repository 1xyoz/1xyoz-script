# Weak Legacy 2 (약한 유산 2 [돌 호흡]) Auto Farm

PlaceId 18337464872, placeVersion 1688 기준. 메뉴는 [1xyoz-ui](https://github.com/1xyoz/1xyoz-ui) v2 `main` 탭.

```lua
loadstring(game:HttpGet("https://raw.githubusercontent.com/1xyoz/1xyoz-script/main/WeakLegacy2/WeakLegacy2.lua"))()
```

## 기능
- 레벨 오토팜: 내 레벨로 받을 수 있는 가장 높은 퀘스트 NPC로 이동 → 퀘스트 수락 → 타깃 몹 뒤에서 M1.
  퀘스트 표는 게임의 `Modules.Items.GetItemInfo`에서 런타임에 읽음 (측정 시 40개, Lv 0 Weak Demons ~ Lv 1850 Gyomei).
- 범위: 전체(보스 포함) / 일반 몹만, 퀘스트 수동 선택, 무기 선택.
- 오토퀘스트: 걸려 있는 퀘스트를 그대로 수행. 온보딩 단계도 처리함:
  Basic Attacks(몹 M1) → Block(몹 앞에서 블록) → Dash(`Movement.DashEvent`) → Practice Breathing(`Events.Breathing` Begin/StopHamonBreathing) →
  Buy Katana(`Events.TeacherEvents.S1`, 100엔, 돈 없으면 몹 잡아서 모음) → Meet Quest Dummy 1(`Remotes.OnboardingProgress`).
- 표에 없는 다른 퀘스트는 레벨 몹을 잡음. "모르는 퀘스트 자동 포기"(기본 꺼짐)를 켜면 `QuestQuit`.
- 무기 사라지면 리스폰 (레벨업 뒤 Combat 툴이 사라지고 리스폰 때만 다시 지급되는 걸 관찰함).
- 이동 방식: TP(기본, 순간이동) / 비행. 비행은 렉백이 나서 TP를 기본으로 함 (383 studs TP 후 3초간 되돌림 없음 확인).
- UI 크기: 터치 기기면 1xyoz-ui 최대 배율을 1.30으로 허용 (Delta/Android에서 KeyboardEnabled가 켜지면 1.0으로 줄어들던 문제, 1316x823 태블릿에서 1.234로 복구 확인).
- Anti-AFK, 비행 속도 / 뒤 거리 / 높이 / 공격 간격 슬라이더.

## 사용한 게임 경로 (placeVersion 1688에서 측정)
| 용도 | 경로 |
|---|---|
| 퀘스트 NPC | `Workspace.TalkNPC.<이름>.Info.Type == "QuestGiver"` |
| 퀘스트 데이터 | `require(ReplicatedStorage.Modules.Items).GetItemInfo(npc, "NeedLVL" / "Target" / ...)` |
| 퀘스트 수락 | `Events.QuestTake:FireServer(npc, NeedKill, Reward, TargetName, QuestName)` |
| 퀘스트 포기 | `Events.QuestQuit:FireServer()` |
| 공격 | `Remotes.Attack:FireServer("M1", 툴이름, false)` |
| 몹 | `Workspace.CharactersAndNPCs.<모델>.NPCName` ("Weak Demon_{guid}") |

## 상태
- 확인됨: 몹 데미지, 킬 XP, 레벨업 (Lv 1 → 7), 무기 사라짐 → 리스폰 복구.
- 확인됨: QuestTake 자동 수락 → 완료 → 재수락 ("Demon Quest", Lv 20~25). 온보딩 중에는 서버가 QuestTake/QuestQuit를 무시함.
- 온보딩: Block / Buy Katana / Meet Quest Dummy 1 리모트는 이 계정에서 실제로 통과시킴 (테스트 코드로). Dash는 Q 키 입력으로 통과했고
  스크립트는 그때 나간 `DashEvent` 인자를 그대로 씀. Practice Breathing은 이 계정에서 건너뛰어져서 `Events.Breathing` 방식은 미확인.
  이 계정은 온보딩이 끝나서 스크립트 버전의 온보딩 핸들러 자체는 새 계정에서 아직 안 돌려봄.
- 미확인: 보스 퀘스트 전투,
  `Tanjiro` 퀘스트를 `Tanjiro (Water)` 모델로 잡는 매칭(추정).
- 비행 속도 140 studs/s, 공격 간격 250 ms는 서버 체크 기준으로 보정 안 된 값.
