#!/bin/bash
set -e -o pipefail

execute_backup(){
  DBNAME=$1
  if [[ ${DBNAME} == "" ]]; then
    echo "empty database name"
    exit 1
  fi

  if [[ ${DBNAME} == "template1"  || ${DBNAME} == "postgres" || ${DBNAME} == "rdsadmin" ]]; then
    return
  fi

  DUMP_FILENAME="${DBNAME}.custom.dump"

  CURRENT_DATE="$(date)";
  echo "Backup ${DBNAME} started at ${CURRENT_DATE}"

  mkdir -p ${DUMP_DIR}
  TMP_DUMP_FILEPATH="${DUMP_DIR}/dump.tmp"

  DUMP_FILENAME_LIST=("${DBNAME}.custom.dump")

  if [[ ${HISTORY} == "HDM" ]]; then
    HOUR=`date +%H`
    DATE=`date +%d`
    MONTH=`date +%m`

    DUMP_FILENAME_LIST+=("${DBNAME}.h${HOUR}.custom.dump")
    DUMP_FILENAME_LIST+=("${DBNAME}.d${DATE}.custom.dump")
    DUMP_FILENAME_LIST+=("${DBNAME}.m${MONTH}.custom.dump")
  elif [[ ${HISTORY} == "SEQ" ]]; then
    SEQ=`date +%Y%m%d%H%M%S`
    DUMP_FILENAME_LIST+=("${DBNAME}.${SEQ}.custom.dump")
  fi

  # DUMP_COMPRESSION が空または未設定なら ${VAR:+...} ごと消え、--compress は一切付かない
  # （＝pg_dump 既定の gzip）。PostgreSQL 15以前のクライアントは --compress=zstd を受け付けない
  # ため、15 / 13 タグのイメージは空でビルドされる。既定値と経緯は Dockerfile を参照。
  # なお下の pg_dump -s（スキーマダンプ）には意図的に付けない。平文形式も --compress の対象で
  # はある（PG16以降なら zstd も指定でき、指定すると出力ファイル全体が圧縮される。既定が
  # 「圧縮なし」なだけだ）が、付けると .schema.sql が圧縮バイナリになり、平文SQLを期待する
  # 利用側が壊れる。よってスキーマダンプは平文のままとする。
  pg_dump -Fc ${DUMP_COMPRESSION:+--compress="${DUMP_COMPRESSION}"} -f ${TMP_DUMP_FILEPATH} ${DBNAME} || exit $?
  ls -la ${TMP_DUMP_FILEPATH}
  MD5=$(md5sum "${TMP_DUMP_FILEPATH}")
  echo "MD5: ${MD5}"

  for i in ${!DUMP_FILENAME_LIST[@]}
  do
    DUMP_FILENAME=${DUMP_FILENAME_LIST[$i]}
    DUMP_FILEPATH="${DUMP_DIR}/${DUMP_FILENAME}"
    MD5_FILEPATH="${DUMP_FILEPATH}.md5"
    echo "DUMP FILE(${i}): ${DUMP_FILEPATH}"

    cp ${TMP_DUMP_FILEPATH} ${DUMP_FILEPATH}
    echo ${MD5} > ${MD5_FILEPATH}

    if [[ ${S3_PATH} != "**None**" ]]; then
      aws s3 cp --no-progress "${DUMP_FILEPATH}" "${S3_PATH}"
      aws s3 cp --no-progress "${DUMP_FILEPATH}.md5" "${S3_PATH}"

      if [[ ${MOVE_TO_S3} == "1" ]]; then
        rm ${DUMP_FILEPATH}
        rm ${MD5_FILEPATH}
      fi
    fi
  done

  rm "${TMP_DUMP_FILEPATH}"

  if [[ ${SCHEMA_DUMP} == "1" ]]; then
    TMP_SCHEMA_FILEPATH="${DUMP_DIR}/schema.tmp"
    pg_dump -s -f ${TMP_SCHEMA_FILEPATH} ${DBNAME} || exit $?
    ls -la ${TMP_SCHEMA_FILEPATH}
    SCHEMA_MD5=$(md5sum "${TMP_SCHEMA_FILEPATH}")
    echo "Schema MD5: ${SCHEMA_MD5}"

    for i in ${!DUMP_FILENAME_LIST[@]}
    do
      DUMP_FILENAME=${DUMP_FILENAME_LIST[$i]}
      SCHEMA_FILENAME="${DUMP_FILENAME%.custom.dump}.schema.sql"
      SCHEMA_FILEPATH="${DUMP_DIR}/${SCHEMA_FILENAME}"
      SCHEMA_MD5_FILEPATH="${SCHEMA_FILEPATH}.md5"
      echo "SCHEMA FILE(${i}): ${SCHEMA_FILEPATH}"

      cp ${TMP_SCHEMA_FILEPATH} ${SCHEMA_FILEPATH}
      echo ${SCHEMA_MD5} > ${SCHEMA_MD5_FILEPATH}

      if [[ ${S3_PATH} != "**None**" ]]; then
        aws s3 cp --no-progress "${SCHEMA_FILEPATH}" "${S3_PATH}"
        aws s3 cp --no-progress "${SCHEMA_MD5_FILEPATH}" "${S3_PATH}"

        if [[ ${MOVE_TO_S3} == "1" ]]; then
          rm ${SCHEMA_FILEPATH}
          rm ${SCHEMA_MD5_FILEPATH}
        fi
      fi
    done

    rm "${TMP_SCHEMA_FILEPATH}"
  fi

  CURRENT_DATE="$(date)";
  echo " finished at ${CURRENT_DATE}"
}

if [[ ${PGDATABASE} == "**None**" ]]; then
  if [[ ${ON_EXECUTE_DISCONNECT} == "force" ]]; then
    psql -c "select pg_terminate_backend(pid) from pg_stat_activity where pid <> pg_backend_pid() and usename = '${PGUSER}'" template1
  fi
  DATABASES=$(psql -qAt -c 'select datname from pg_database where datallowconn' template1)
  for DBNAME in ${DATABASES}; do
    execute_backup "${DBNAME}"
  done
else
  if [[ ${ON_EXECUTE_DISCONNECT} == "force" ]]; then
    psql -c "select pg_terminate_backend(pid) from pg_stat_activity where pid <> pg_backend_pid() and usename = '${PGUSER}' and datname = '${PGDATABASE}'" template1
  fi
  execute_backup "${PGDATABASE}"
fi
