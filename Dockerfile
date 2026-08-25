FROM alpine:3

ARG REPO_VERSION="edge"
ARG POSTGRES_VERSION="17"

# tzdata を入れている理由:
#   Alpine は既定でタイムゾーンデータベース（/usr/share/zoneinfo）を持たない。この状態では
#   TZ=Asia/Tokyo を渡しても参照先のゾーン定義が存在せず、BusyBox の date（TZ の解決は
#   musl libc が担う）も go-cron（Go の time パッケージが /usr/share/zoneinfo を読む）も
#   解決に失敗して UTC のまま動く。
#   結果、HISTORY=HDM のときに backup.sh が date +%H / %d / %m で組み立てるスロット名
#   （.h<HH> / .d<DD> / .m<MM>）と go-cron のスケジュールがともに UTC 基準になり、
#   日次スロットの切り替わりが 09:00 JST にずれていた。
#   tzdata を同梱すれば、TZ 環境変数ひとつで go-cron の起動時刻と backup.sh のスロット名の
#   両方が同じローカル時刻に揃う。
#
#   TZ に ENV の既定値は置かない。利用者が TZ を渡さない限り UTC のままとし、既存の
#   ファイル名・実行時刻を変えないためである。ローカル時刻で運用したい場合のみ
#   実行時に TZ を指定する（例: ECS タスク定義の環境変数 TZ=Asia/Tokyo）。
RUN apk update \
 && apk add --repository https://dl-cdn.alpinelinux.org/alpine/${REPO_VERSION}/main --repository https://dl-cdn.alpinelinux.org/alpine/${REPO_VERSION}/community bash py3-pip aws-cli curl tzdata postgresql${POSTGRES_VERSION}-client \
 && curl -L --insecure https://github.com/odise/go-cron/releases/download/v0.0.6/go-cron-linux.gz | zcat > /usr/local/bin/go-cron \
 && chmod u+x /usr/local/bin/go-cron \
 && rm -rf /var/cache/apk/*

# see http://godoc.org/github.com/robfig/cron#hdr-Predefined_schedules
ENV SCHEDULE **None**

ENV PGHOST **None**
ENV PGUSER **None**
ENV PGPASSWORD **None**
ENV PGDATABASE **None**
ENV S3_PATH **None**
ENV AWS_ACCESS_KEY_ID ""
ENV AWS_SECRET_ACCESS_KEY ""
ENV AWS_DEFAULT_REGION "ap-northeast-1"
ENV DUMP_DIR "/dump"
ENV SCHEMA_DUMP "0"

# pg_dump のカスタム形式ダンプに使う圧縮方式（pg_dump --compress=METHOD[:DETAIL] にそのまま渡す）。
#
# 既定を zstd:1 にしている理由:
#   pg_dump -Fc の既定圧縮は gzip だが、実測（対象は約64GiB相当のDB）では 18分48秒のダンプの
#   うち 10分57秒（58%）が gzip の圧縮計算に費やされていた。zstd:1 に変更したところ
#   7分30秒（59%減）に短縮され、出力サイズも 4.7GiB → 3.25GiB（31%減）と縮んだ。
#   速くなった実因は、zstd が 1バイトあたりの処理として単純に速いことにある。pg_dump の圧縮は
#   gzip も zstd もシングルスレッドで動く（マルチスレッド圧縮は有効化されていない）ため、
#   ホストのコア数は速度差に無関係だ。速度・サイズの双方が改善するためトレードオフが存在しない。
#
# ビルド引数にしている理由:
#   pg_dump の --compress が zstd / lz4 を受け付けるのは PostgreSQL 16 以降であり、
#   15以前のクライアントに --compress=zstd を渡すと
#   `invalid value "zstd:1" for option -Z/--compress` で即座に失敗する。
#   そのため 15 / 13 タグのビルドでは空文字を渡し、圧縮オプション自体を付けない
#   （＝pg_dump 既定の gzip）運用とする。build-args の指定は .github/workflows/build.yml を参照。
#
# 空文字は「圧縮オプションを付けない」を意味する。他の ENV が使う "**None**" 方式ではなく
# 空文字を採用しているのは、backup.sh 側で ${VAR:+...} により展開ごと消せるようにするため。
ARG DUMP_COMPRESSION="zstd:1"
ENV DUMP_COMPRESSION=${DUMP_COMPRESSION}

ADD run.sh /app/run.sh
ADD backup.sh /app/backup.sh

WORKDIR /app

CMD ["/app/run.sh"]
