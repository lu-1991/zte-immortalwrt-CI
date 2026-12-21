# 输入：gh cache list -R <repo> --limit 200 --json id,key,createdAt
# 输出：TSV（id<TAB>key）—— 每个缓存族只保留 createdAt 最新的一条，其余为待删项。
#
# 本仓库缓存族划分（与 .github/workflows/build.yml 的 key 命名一致）：
#   ponwrt-tc-<source-slug>-<ref>-<commit>        -> 去掉末尾短提交号
#   ponwrt-cc-<source-slug>-<ref>.<run>.<attempt> -> 去掉末尾 run/attempt
#   ponwrt-<source-slug>-dl-<ref>-<YYWW>          -> 去掉末尾周号
# 其余 key 按原样分组。
def family:
  if startswith("ponwrt-tc-") then
    sub("-[0-9a-f]{7,40}$"; "")
  elif startswith("ponwrt-cc-") then
    sub("\\.[0-9]+\\.[0-9]+$"; "")
  elif (startswith("ponwrt-") and contains("-dl-")) then
    sub("-[0-9]{6}$"; "")
  else
    .
  end;

sort_by(.createdAt)
| reverse
| group_by(.key | family)
| map(
    sort_by(.createdAt)
    | reverse
    | .[1:][]
    | [.id, .key]
    | @tsv
  )
| .[]
