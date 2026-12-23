# app-ads.txt 정적 파일 게시

이 작업의 최종 변경 범위는 `Prontend` 폴더다. 앱의 광고 설정은 유지하며, 백엔드 애플리케이션 수정 없이 웹서버의 정적 파일 제공 기능으로 게시한다. 외부 서버 설정·배포는 수행하지 않았다.

## 전달할 파일

- 원본: [app-ads.txt](app-ads.txt)
- 공개할 주소: `https://ticket-diary.com/app-ads.txt`
- 내용:

  ```text
  google.com, pub-2709534538423826, DIRECT, f08c47fec0942fa0
  ```

`scripts/configure_ads.py`를 실행하면 이 파일과 `build/admob/<플랫폼>/app-ads.txt`가 생성된다. 앱 assets에 포함하거나 앱을 빌드하는 것만으로 도메인에 게시되지는 않는다. 해당 도메인을 관리하는 웹서버/호스팅에 파일을 올려야 한다.

## 웹서버 담당자의 적용 순서

1. 도메인에 기존 정적 웹루트가 있다면 그 루트에 파일을 업로드한다. 이미 app-ads.txt가 있으면 다른 판매자 행을 보존하고 Google 행을 병합한다.
2. 모든 요청을 API로 프록시하는 Nginx 구조라면 정적 파일을 위한 정확한 경로를 별도로 추가할 수 있다. 아래는 **예시**이며, 실제 서버 파일 경로와 기존 설정을 확인해 적용한다. 백엔드 저장소 밖의 정적 파일 디렉터리를 사용한다.

   파일 배치 예: `/srv/ticketdiary-public/app-ads.txt`

   `ticket-diary.com`의 HTTPS `server` 블록에 추가할 예:

   ```nginx
   location = /app-ads.txt {
       alias /srv/ticketdiary-public/app-ads.txt;
       default_type text/plain;
       auth_basic off;
   }
   ```

3. Nginx 실행 사용자가 파일을 읽고 상위 디렉터리에 접근할 수 있도록 권한을 확인한다. `nginx -t`로 설정을 검사한 뒤 기존 운영 방식으로 Nginx 설정을 다시 불러온다. 백엔드 API 서비스 재시작은 필요 없다.
4. CDN/WAF/별도 인증 계층도 해당 공개 경로를 차단하지 않는지 확인한다. 기존 도메인의 다른 경로는 유지한다.
5. 외부에서 확인한다.

   ```sh
   curl -i https://ticket-diary.com/app-ads.txt
   ```

   HTTP 200, `Content-Type: text/plain`, 위 원문이 반환되어야 한다. 로그인 화면이나 HTML 페이지가 표시되면 완료된 상태가 아니다.

Nginx 운영 설정과 서버 접근 정보는 저장소에 없어 실제 설정 위치·업로드 명령은 서버 담당자가 확인해야 한다. 서버 권한이 없으면 이 안내와 파일 하나를 담당자에게 전달한다. 다른 호스팅을 이용해도 목표 도메인의 해당 URL로 제공하는 설정은 필요하다.

## 게시 후 앱 관리자가 할 일

스토어 개발자 웹사이트/마케팅 URL에 `https://ticket-diary.com`을 등록하고 AdMob에서 app-ads.txt 상태 및 앱 인증을 확인한다. 기존 점검에서 운영 URL은 HTTP 404였다. 게시 완료 여부는 배포 후 다시 확인해야 한다.

공식 안내: [Google AdMob app-ads.txt 설정](https://support.google.com/admob/answer/9363762?hl=ko)
