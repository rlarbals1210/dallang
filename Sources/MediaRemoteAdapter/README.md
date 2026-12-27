# MediaRemoteAdapter

macOS의 "지금 재생 중" 정보를 읽는 부품이다. [ungive/mediaremote-adapter](https://github.com/ungive/mediaremote-adapter)를
라이선스(BSD 3-Clause, [LICENSE](LICENSE))와 함께 그대로 가져왔다.

- 가져온 버전: 커밋 `9e9dcbe4f05e322a35e818c256b3e960c3a74f28` (2026-11-27, v0.9.1 이후)
- `include/`, `src/`: 원본 그대로. 테스트용 파일(`src/test/*.m`, `src/adapter/test.m`)만 뺐다.
- `ParentWatch.c`: Dallang이 더한 파일. Dallang이 갑자기 꺼지면 이 부품도 꺼지게 한다.
- `mediaremote-adapter.pl`: `/usr/bin/perl` 이 실행하는 스크립트. 원본(`bin/`)에서 `.framework` 대신 `.dylib` 경로를
  받도록 한 곳만 고쳤다.

새 버전으로 바꿀 때는 원본의 변경을 읽고, 위 커밋과 이 문서를 함께 고친다.
