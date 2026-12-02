# hermes-host

[English](README.md) · 한국어

홈서버에서 [Hermes Agent](https://github.com/NousResearch/hermes-agent)를 **인스턴스(용도)마다 컨테이너 하나씩** 띄우는 비공개 래퍼다. `openclaw-host`에서 운영하며 배운 것(실행 스크립트, NAS·S3 백업)을 Hermes 공식 이미지 위로 옮겼다.

- 이미지: `nousresearch/hermes-agent:v0.23.5` (digest 고정, [bin/hermes-host](bin/hermes-host) 맨 위 `IMAGE`)
- 데이터: `~/hermes/<인스턴스>/` → 컨테이너의 `/opt/data` (Hermes home: 설정, `.env`, 메모리, 스킬, 세션 DB)
- 컨테이너 이름: `hermes-<인스턴스>`

## 왜 인스턴스마다 컨테이너인가

Hermes에도 "프로필"이 있지만, 한 Hermes home 안의 프로필들은 **ChatGPT/Codex·Anthropic OAuth 로그인을 공유**하고(`auth.json` 하나), 에이전트는 home 전체를 읽을 수 있다. 비즈니스용처럼 계정·봇·비밀값이 섞이면 안 되는 에이전트는 home 자체를 나눠야 하고, 그게 컨테이너 하나다. 한 인스턴스가 죽거나 업그레이드가 깨져도 다른 인스턴스는 그대로 돈다.

같은 계정을 써도 되는 보조 에이전트(예: 같은 회사의 분석 전용 봇)는 그 인스턴스 안에서 Hermes 프로필로 나누면 된다.

## 처음 띄우기 (예: `business`)

서버에서:

```bash
git clone https://github.com/wooogy-hq/hermes-host.git ~/hermes-host
~/hermes-host/bin/hermes-host up business
```

설정이 없어도 게이트웨이는 대기 상태로 떠 있다. 이제 대화형 설정(TTY 필요):

```bash
ssh -t <server> '~/hermes-host/bin/hermes-host setup business'
```

`setup`에서 고를 것:

1. **모델**: `ChatGPT / Codex Subscription` (`openai-codex`). API 키 없이 구독으로 돈다. 비즈니스용 ChatGPT 계정으로 로그인할 것. 따로 하려면:
   ```bash
   ssh -t <server> '~/hermes-host/bin/hermes-host hermes business auth add openai-codex --type oauth --no-browser'
   ```
2. **Discord**: 이 인스턴스 전용 봇을 새로 만들어 토큰을 넣는다. 다른 인스턴스와 같은 토큰을 쓰면 안 된다.
3. **허용 사용자**: `DISCORD_ALLOWED_USERS`에 쓸 사람의 Discord 사용자 ID. 비워 두면 전부 거부된다(기본값이 안전한 쪽).

값은 `~/hermes/business/.env`와 `config.yaml`에 저장된다. 바꾼 뒤에는:

```bash
~/hermes-host/bin/hermes-host restart business
~/hermes-host/bin/hermes-host logs business -f
```

### 권장 보안 설정 (`~/hermes/business/config.yaml`)

```yaml
approvals:
  mode: smart        # 보조 모델이 위험도 판정, 애매하면 사람에게 묻는다
  approvers: []      # 단체 채널에서 아무나 승인 버튼을 누르지 못하게. 요청자·관리자만
platforms:
  discord:
    unauthorized_dm_behavior: ignore   # 모르는 사람에게 페어링 코드를 보내지 않는다
```

셸 명령은 이 컨테이너 안에서 돈다. 호스트 경로는 `~/hermes/<인스턴스>`만 마운트되고 docker 소켓도 없다. 즉 컨테이너가 샌드박스 경계다.

## 명령

```
hermes-host up <name>          만들기/시작
hermes-host setup <name>       hermes setup (대화형)
hermes-host hermes <name> …    아무 hermes 명령 (예: doctor, auth add …, profile list)
hermes-host env <name> KEY     .env 값을 숨김 입력으로 (봇 토큰 등)
hermes-host restart <name>
hermes-host logs <name> [-f]
hermes-host down <name>        컨테이너 삭제, 데이터는 남김
hermes-host upgrade <name>     IMAGE를 바꾼 뒤 재생성
hermes-host ls
```

환경변수: `HERMES_ROOT`(기본 `~/hermes`), `HERMES_MEMORY`(기본 `4g`), `HERMES_IMAGE`.

## 업그레이드

[Docker Hub 태그](https://hub.docker.com/r/nousresearch/hermes-agent/tags)에서 `vX.Y.Z`(canary·rc 말고)를 골라 digest와 함께 `bin/hermes-host`의 `IMAGE`를 바꾸고 커밋한 뒤:

```bash
~/hermes-host/bin/hermes-host upgrade business
```

Hermes는 릴리스가 잦다(2026-11에만 v0.23.0~0.23.5). 업그레이드 전에 백업을 한 번 돌릴 것.

## 백업

[bin/backup.sh](bin/backup.sh): 모든 인스턴스를 NAS에 하드링크 스냅샷으로 남기고(바뀐 파일만 새로 저장), SQLite DB(`state.db` 등)는 온라인 백업 API로 일관되게 복사한다. `~/.config/restic/hermes.env`가 있으면 restic으로 S3에 암호화 업로드하고, 실패하면 텔레그램으로 알린다.

```cron
45 19 * * * $HOME/hermes-host/bin/backup.sh >> $HOME/hermes-backup.log 2>&1
```

restic env 형식은 openclaw-host와 같다(`RESTIC_REPOSITORY`, `RESTIC_PASSWORD_FILE`, `AWS_*`, 선택 `TELEGRAM_BOT_TOKEN`/`ALERT_CHAT_ID`). 같은 S3 버킷을 쓰면 접두사를 `restic-hermes/`로 따로 두고 IAM도 추가 전용으로.

## 하지 말 것

- `docker run --init` / `--user`: 이미지의 s6 `/init`이 PID 1이어야 한다(좀비 정리, 게이트웨이 감독). uid는 `HERMES_UID/GID`로 맞춘다. 둘 다 `bin/hermes-host`가 처리한다.
- 같은 인스턴스 폴더를 두 컨테이너에 마운트: 메모리 DB가 깨진다.
- 대시보드·API 서버를 `0.0.0.0`으로 열기: API 키가 들어 있다. 필요하면 `ssh -L`로.

## OpenClaw work 에이전트 옮기기 (나중에)

Hermes에 OpenClaw 이전 도구가 있다. 미리보기부터:

```bash
~/hermes-host/bin/hermes-host up work
# openclaw 상태를 읽기 전용으로 넣어 dry-run (경로는 그때 맞춘다)
~/hermes-host/bin/hermes-host hermes work import-agent openclaw --dry-run
```

디스코드 채널별 라우팅(#analysis → GA 전용 에이전트)은 Hermes 프로필 + 봇 분리로 다시 설계해야 한다.
