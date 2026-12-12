#!/usr/bin/env bash
# Feasibility benchmark: llama.cpp vs llama3.java on the same GGUF model.
# Usage: ./bench.sh <model.gguf> [threads] [runs]
# Expects ~/llama.cpp/build/bin/llama-bench and ~/llama3.java/llama3.jar to exist
# (override with LLAMA_BENCH / LLAMA3_JAR).
set -euo pipefail

MODEL="${1:?usage: ./bench.sh <model.gguf> [threads] [runs]}"
THREADS="${2:-$(nproc)}"
RUNS="${3:-5}"
PROMPT_TOKENS=512
GEN_TOKENS=128

LLAMA_BENCH="${LLAMA_BENCH:-$HOME/llama.cpp/build/bin/llama-bench}"
LLAMA3_JAR="${LLAMA3_JAR:-$HOME/llama3.java/llama3.jar}"
OUT="results_${TAG:+${TAG}_}$(basename "$MODEL" .gguf)_t${THREADS}_$(date +%Y%m%d_%H%M%S)"
mkdir -p "$OUT"

echo "== Machine =="
{ uname -a; lscpu | grep -E 'Model name|^CPU\(s\)' || true;
  grep -m1 Features /proc/cpuinfo || true; java -version 2>&1; } | tee "$OUT/machine.txt"

echo "== llama.cpp: pp${PROMPT_TOKENS} / tg${GEN_TOKENS}, ${THREADS} threads, ${RUNS} reps =="
"$LLAMA_BENCH" -m "$MODEL" -p "$PROMPT_TOKENS" -n "$GEN_TOKENS" -t "$THREADS" -r "$RUNS" \
  | tee "$OUT/llama_cpp.txt"

# Build a prompt of roughly PROMPT_TOKENS tokens (~0.75 words per token).
PARA="The history of computing spans mechanical calculators, vacuum tubes, transistors, integrated circuits and modern multicore processors with vector units. "
PROMPT=""
while [ "$(echo "$PROMPT" | wc -w)" -lt $((PROMPT_TOKENS * 3 / 4)) ]; do PROMPT+="$PARA"; done
PROMPT+=" Summarize the text above in one paragraph."

echo "== llama3.java: 1 warm-up run + ${RUNS} measured runs =="
echo "run,prompt_tok_s,prompt_tokens,gen_tok_s,gen_tokens" > "$OUT/llama3_java.csv"
for i in $(seq 0 "$RUNS"); do
  LINE=$(java --enable-preview --add-modules jdk.incubator.vector \
      -Djava.util.concurrent.ForkJoinPool.common.parallelism="$THREADS" \
      -jar "$LLAMA3_JAR" --model "$MODEL" --prompt "$PROMPT" \
      --max-tokens $((PROMPT_TOKENS + GEN_TOKENS + 64)) --temperature 0 --seed 42 --stream false \
      2>&1 >/dev/null | grep -E 'prompt: .* tokens/s' | tail -1)
  # Line format: context: X/Y prompt: P tokens/s (N) generation: G tokens/s (M)
  P=$(echo "$LINE" | sed -E 's/.*prompt: ([0-9.]+) tokens\/s \(([0-9]+)\).*/\1,\2/')
  G=$(echo "$LINE" | sed -E 's/.*generation: ([0-9.]+) tokens\/s \(([0-9]+)\).*/\1,\2/')
  if [ "$i" -eq 0 ]; then echo "warm-up: $LINE"; continue; fi
  echo "run $i: $LINE"
  echo "$i,$P,$G" >> "$OUT/llama3_java.csv"
done

echo "== llama3.java averages =="
awk -F, 'NR>1 {p+=$2; g+=$4; n++} END {printf "prompt %.2f tok/s, generation %.2f tok/s (n=%d)\n", p/n, g/n, n}' \
  "$OUT/llama3_java.csv" | tee "$OUT/llama3_java_avg.txt"
echo "Results saved in $OUT/"