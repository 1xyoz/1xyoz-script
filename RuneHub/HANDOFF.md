# RuneHub handoff (2026-12-01)

## Request
룬테리아 RPG [사막 업데이트!!] 에서 1xyoz 계정을 키우는 고퀄리티 허브. 기능을 최대한 많이 넣고,
마지막에 AI 스마트 오토팜으로 계정을 빠르게 성장시킬 것. 이후 "성능 10배" 요청으로 효율을 파고듦.

## 측정 환경
PlaceId 136684640112902, GameId 7795923282, placeVersion 7100.
Delta 1.0.747.1486, 브리지 클라이언트 0.2.0, 계정 1xyoz (userId 2620838040).
세션 중 레벨 1 -> 54, 처치 573, 골드 50050.

## 게임 구조 (실측)
- 네트워크: `ReplicatedStorage.Blink.Client` 를 require 하면 함수형 API. `X.Fire(...)` 는 RemoteEvent,
  `X.Invoke(...)` 는 RemoteFunction. 레이트 리밋은 `Modules.Shared.RemoteRateLimits`
  (DamageEntity 2초당 64, QuestStart/QuestComplete 2초당 4 등).
- 플레이어 데이터: `PlayerGui.__PlayerData.<UserId>` 아래 Stats, Items, Quests, Attributes, Points,
  EquippedSlots, ActiveArmor, Hotbar. 전부 ValueBase 라 즉시 읽힘.
- 공격: 장착한 Tool 의 `Activate()` 를 호출하면 게임 자체 `Context.Client.toolSetup.Melee` 가
  히트박스 판정 후 `DamageEntity.Fire(mob)` 를 보냄. DamageEntity 직접 호출은 서버가 스윙 창으로 막음
  (직접 3회 호출해도 체력 변화 없음).
- 스킬: `Modules.Client.CustomCAS.StartContextInput` 의 업밸류에 키 바인드 표가 있음.
  `getupvalues` 로 읽어 VirtualInputManager 로 키를 눌러 발동. 세션 중 Double Slash, Leaf Slash,
  Timber Fall 확인.
- 퀘스트: `Modules.Shared.QuestLibrary` 가 모든 퀘스트 정의. `QuestStart.Invoke(이름)`,
  `TalkToNPC.Fire(NPC인스턴스)`, `QuestComplete.Invoke(이름)`. NPC 근처여야 수락됨
  (203 스터드 떨어진 곳에서 호출하면 false).
- 제작: `CollectionService:GetTagged("Smithery")` 가 제작 NPC. 레시피는
  `ReplicatedStorage.NPCPublic.<NPC이름>` JSON 의 Smithery 목록.
  호출은 `CraftItem.Invoke({분류, 이름}, NPC인스턴스, 개수)`.
  레시피를 가진 NPC 가 아니면 서버가 "Item does not exist" 로 거부함 (Crafting2 로 Wood Rune 시도 시 재현).
- 레벨 게이트: `Modules.Shared.LevelGate.CanInteract` 가 내 레벨이 몹 요구 레벨보다 낮으면 false.
  Cursed Forest (Lv80 몹) 에서 레벨 49로 44마리 앞에서 45초 공격 -> 데미지 0, 피격 0.
  즉 내 레벨보다 높은 몹은 때릴 수 없음.

## 핵심 수치 (실측)

### 지역 XP 상한 (가장 큰 손실 요인)
`GameConfig.OverLevelXP` = { Enabled true, Rate 0.05, Zones { Forest 30, Dark Forest 80,
Cursed Forest 230, Desert 360, Frostbite Winter 390, Desert Ruins 450 } }.
내 레벨이 그 지역 상한을 넘으면 XP 가 5% 로 깎임.

레벨 50 시점 처치당 XP:
| 몹 | 지역 | 상한 | 체력 | XP/킬 |
|---|---|---|---|---|
| Grass Monster | Forest | 30 | 15 | 1.0 |
| Spike Grass Monster | Forest | 30 | 70 | 2.8 |
| Dark Grass Monster | Dark Forest | 80 | 150 | 61 |
| Dark Spike Grass Monster | Dark Forest | 80 | 350 | 202 |

20배 차이. 이전 버전 AI 는 레벨 13 때 측정한 Grass Monster 값을 레벨 46까지 그대로 써서
상한 넘은 Forest 를 계속 골랐음.

### 처치당 XP 는 체력에 거의 비례
체력 150 -> 61 XP (0.41), 체력 350 -> 160~202 XP (0.46~0.58).
그래서 추정식을 `0.5 * 체력 / (처치시간 + 1.3초)` 로 바꿈. 이전의 레벨 기반 `(Lv+5)^1.35` 는 버림.

### 무기 (레벨업 때 재장착이 없던 버그)
레벨 50 에 Dark Grass Scythe (Lv50, DPS 38.8) 를 이미 소유했는데 Dark Grass Sword (Lv30, DPS 20.6) 를
계속 들고 있었음. 같은 몹 (Dark Spike Grass Monster) 45초:
- Dark Grass Sword: 7킬, 28.2 XP/초
- Dark Grass Scythe: 16킬, 65.5 XP/초 (2.3배)

### 히트박스 높이 한계
게임 판정은 `GetPartBoundsInBox(CFrame.new(HRP + (0,0.5,0)), Vector3(R*2, 6, R*2))` 에
XZ 원 반지름 R (= Tool 속성 `HitRadius`) 를 추가로 검사. Dark Grass Scythe 는 R = 9.
판정을 그대로 재현해 Dark Spike Grass Monster 상대로 스윕:
| 높이 | 상자 안 파트 수 |
|---|---|
| 0 ~ 3 | 7 ~ 11 (los true) |
| 4.5 | 0 |
| 6 | 0 |

**높이 4.5 는 아예 안 닿음.** 직전 버전이 "피격 거의 없음" 이었던 건 안전해서가 아니라 공격이 닿지 않아서였고,
몹이 점프할 때만 우연히 맞았음. 기본 높이를 3 으로 내리고 상한을 걸었음.

### 거리와 피격
수평 거리를 좁혀도 동시 타격 수는 안 늘고 피격만 늘어남 (전부 높이 4.5, Scythe, Dark Spike):
| 거리 | 범위 안 평균 | 피격 데미지 |
|---|---|---|
| 5.5 | 1.97 | 240 |
| 4.0 | 2.00 | 360 |
| 2.5 | 2.00 | 600 |

몹을 모아놓고 정지 호버하는 방식은 못 씀: 18초 어그로 수집 중 240~480 데미지.
계속 움직이는 (매 틱 재배치) 방식이 안전의 핵심.

### 회복 분수
`CollectionService:GetTagged("Fountain")` -> Workspace.Map.Assets.Healing Fountain,
Heal 파트 (-14.0, 2.7, 441.1), 모델 속성 Timer 30.
Heal 파트 위에 서면 즉시 회복 (423 -> 520, 0.5초). 쿨다운 30초.

### 스탯 (GameConfig.Attributes)
| 스탯 | 상한 | 포인트당 | 마일스톤 |
|---|---|---|---|
| Strength | 400 | 데미지 +0.02% | 관통, 보스 데미지, 스킬 데미지 |
| Constitution | 400 | 체력 +0.02% | 피해 감소 |
| Dexterity | 75 | - | 25/75 에서 공격 쿨다운 -5% 씩, 상한에서 치명타 확률 x1.5 치명타 배수 1.5->2.5 |
| Experience | 400 | XP +0.1% | XP 2배 확률 누적 +10%, 골드와 행운 |

민첩이 75 포인트로 가장 싸게 DPS 를 올림. 경험이 XP 효율 최고. 힘은 포인트당 가장 약함.
머리 위 위치로 거의 안 맞으니 체력은 0. 그래서 "AI 최적" 모드 = 민첩 75 -> 경험 -> 힘.

### 제작 성공 기록
- Wood Rune (Accessory, Lv10): Wood 6, Tangled Vine 3, 골드 300 -> 성공
- Grass Rune (Armor, Lv15, 체력 200): Silver Rune 3, Grass Sword 3, Grass Fiber 16, Green Sap 13,
  Verdant Seed 1, 골드 500 -> 성공. Silver Rune 은 숲 상점에서 50골드에 구매 가능
- 최대 체력 721 -> 951 로 상승
- 다음 목표 Dark Grass Rune (Lv40, 체력 350): Shadow Seed 2 와 Shadow Sap 1 개 부족

## 고친 버그
1. **리모트 영구 대기.** RemoteFunction 은 서버가 처리할 게 없으면 응답을 아예 안 함.
   ClaimIndexReward, ClaimMobIndexReward 는 12초 넘게 무응답 (받을 보상이 없을 때).
   완료 조건이 안 된 QuestComplete 도 같음. 이전 버전은 그 자리에서 AI 전체가 멈췄고
   증상은 상태가 "정비" 또는 "퀘스트" 에서 굳고 사냥 영구 정지.
   -> Invoke 전부에 5초 제한 시간, 계획 스레드에 25초 워치독, 보상 수령은 비동기 + 120초 간격.
2. **레벨업 때 장비 재검사 없음** -> Stats.Level 변경 감시 추가, Absent 목록도 초기화.
3. **학습값이 레벨 변화를 무시** -> 측정 당시 레벨을 같이 저장, 15레벨 이상 벌어지면 폐기하고 재측정.
4. **탐색 부재** -> 45초마다 미측정 후보를 한 창 직접 측정.
5. **높이 4.5 가 히트박스 밖** -> 상한 3 으로 고정.
6. **탭 객체의 `Button` 필드가 `Button()` 메서드와 충돌** -> `TabButton` 으로 개명 (초기 로드 실패 원인).
7. Luau 메인 청크 로컬 200개 한도 -> 제작 함수들과 탭 구성을 do 블록과 함수로 분리. 여유 약 10개.

## 미확인
- 전체 XP/시간 개선 수치. 개별 레버는 다 측정했지만 합친 결과는 못 냄 (아래 참고).
- 높이 3 에서 받는 피격량.
- 큰 몹 (Ancient Weapon 계열, Lv360 이상) 의 자동 위치. 레벨이 모자라 접근 불가.
- 액세서리 자동 장착 (슬롯 최대 1개, Wood Rune 획득 후 장착은 확인됨).
- 비행, 노클립, 무한 점프, 재접속, 저사양, 설정 저장과 불러오기.
- 포션 자동 사용은 구현 안 함 (보유 포션이 없어 검증 불가).

## 세션 종료 시점 상태 (중요)
플레이 88분 뒤 **서버가 이 캐릭터의 전투를 더 이상 처리하지 않음.**
지상, 몹과 3스터드, 무기 정상, 실제 스윙 15회 -> 몹 체력 350 그대로. 몹도 나를 전혀 때리지 않음.
한 시간 전 같은 자리 같은 테스트는 350 -> 269 로 들어갔음. `CanInteract` 는 클라이언트에서 true.
`__MacroCheck` 의 Locked 는 false 로 돌아왔지만 전투는 여전히 안 됨.

세션 중 게임의 매크로 검사 UI 가 떴고 그 문구는 "시간 초과! 코드를 입력할 때까지 XP 와
몬스터 드랍이 막힙니다". 순간이동 수백 번과 비정상적인 처치 속도가 누적된 결과로 보임.

매크로 검사 코드 자동 입력 기능은 **의도적으로 제거함.** 사람이 직접 하라고 있는 장치라 자동화하지 않음.
지금은 검사가 뜨면 알림을 띄우고 자동 사냥을 끔.

## 다음 단계
1. 전투가 되살아나는지 확인 (코드 입력 또는 재접속 여부는 사용자 판단).
2. 살아나면 AI 를 한 번 길게 돌려 XP/시간 기준값을 다시 측정.
3. Dark Grass Rune 제작 (Shadow Seed 2, Shadow Sap 1 만 더 모으면 됨) -> 체력 350.
4. Cursed Forest 는 레벨 80 부터. 거기 몹은 체력 750~1580 이라 처치당 XP 가 크게 뛴다.
