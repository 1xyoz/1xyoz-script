# 1xyoz Hydra v1.1

## 실행

설치된 Delta에서:

```lua
loadstring(readfile("1xyoz-hydra/HydraFarm.lua"))()
```

처음 설치할 때는 HydraFarm.lua 전체를 실행하세요.

## 조작

- **auto farm**: 시작 / 중지.
- **정지**: 진행 중인 작업 중지.
- **상자 확인 후 정지**: 접근 후 상자 소멸을 확인하면 정지. 획득 확정 표시는 아닙니다.
- **빠른 이동**: ON이면 상자가 없을 때 확인 대기와 이동 간격 생략.
- **서버 선택**: 빈 서버 / 오래된 서버 / 무작위.
- **방문 기록 초기화**: 정지 상태에서만 가능. 초기화 전에는 방문한 서버를 다시 고르지 않습니다.
- **unload**: 스크립트 종료.
- **Toggle UI**: 창 표시 / 숨김.

기본 대상은 제2해역입니다. 서버 로딩, 캐릭터 준비, 서버 목록 조회에는 시간이 필요합니다. 이동 실패 시 재시도 간격이 적용됩니다.

## 검증

Delta에서 컴파일, UI 생성, 요청한 문구 변경, 제거한 버튼·설명·시작 로그가 없는지 확인했습니다. Code 폰트를 사용합니다. 제어 루프 검사에서 빈 서버의 추가 대기는 0초였고, 상자가 있으면 서버 이동보다 수집을 먼저 처리했습니다. 실제 상자 보상 획득은 미검증입니다.

## 소스

UI 원본: https://github.com/1xyoz/1xyoz-ui

controller.lua와 ui.lua를 수정한 후 `python3 build.py`로 단독 실행 파일을 생성합니다.

GitHub: https://github.com/1xyoz/1xyoz-script/tree/main/HydraFarm

```lua
loadstring(game:HttpGet("https://raw.githubusercontent.com/1xyoz/1xyoz-script/main/HydraFarm/HydraFarm.lua"))()
```
