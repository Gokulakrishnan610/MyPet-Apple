# Rova on Apple M2

Measured on the target MacBook Pro, model Mac14,7, with 8 GB of unified memory, eight CPU cores, macOS 26.5, and Ollama 0.21.0. Rova’s process used about 49 MiB of resident memory after its first chat request. Ollama reported no model loaded after that request.

## Text model comparison

Each test ran one model at a time with a 2,048-token context and `keep_alive: 0`. The three test prompts ask for two English file-organization tips, the same task in Tamil, and a simple arithmetic explanation. For the configured-limit run, non-thinking replies could use 512 output tokens and reasoning could use 1,024. The speed ranges span both runs and include variation from other activity on the Mac. Reasoning throughput counts hidden thinking tokens.

| Model | Peak loaded model | Generation rate | English first answer | Arithmetic first answer |
| --- | ---: | ---: | ---: | ---: |
| Qwen 2.5 1.5B Q4_K_M | 1,290 MiB | 44–67 tokens/s | 2.60 s after initial setup | 0.98–1.27 s |
| Qwen3 1.7B Q4_K_M | 1,569 MiB | 15–44 tokens/s | 2.57–2.75 s | 54.22 s at the configured limit |
| Gemma 3 1B IT Q4_0 QAT | 1,621 MiB | 44–49 tokens/s | 1.86 s | 1.08 s |

The first Qwen 2.5 request after download took 27.76 seconds to show text, including 27.05 seconds of Ollama load time. Both models got the arithmetic answer right at the configured limits. Qwen3 ran out of tokens before showing an answer at the initial 512-token reasoning limit. Both Qwen models produced poor Tamil answers on the file-organization prompt. Gemma gave understandable Tamil tips, though the advice was generic. Its arithmetic answer was internally inconsistent, so it is reserved for the Tamil route.

Qwen 2.5 1.5B is the default for everyday English text. Qwen3 1.7B is available for explicitly requested thinking. Auto selects Gemma 3 1B for Tamil text. The measurements favor these models for a small local setup and illustrate the cost of reasoning mode. This is a three-prompt check on this Mac. The loaded-model figures come from Ollama and do not represent all application and system memory.

Run `python3 scripts/benchmark.py` while the local server is active. The raw results from this Mac are in [the initial run](build/benchmark.jsonl), [the configured-limit run](build/benchmark-app-limits.jsonl), and [the Gemma run](build/benchmark-gemma.jsonl).


## Speech and vision checks

The CPU-only Whisper Base Q5_1 engine used two threads. It transcribed a 1.75-second English system-voice sample correctly in 1.31 seconds. It transcribed a 1.94-second Tamil system-voice sample in 1.46 seconds with one spelling error. These fixtures test the transcription engine without microphone input.

Moondream 1.8B returned empty text through the default Ollama template on this installation. Rova uses the raw image question format, which correctly identified a red square in the synthetic test.
