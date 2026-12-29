# Third-party notices

Microphonia's license does not replace the licenses below.

## Bundled components

### Speaker matching — CAM++

The iPhone app includes the unchanged [CAM++ Core ML conversion](https://huggingface.co/aufklarer/CamPlusPlus-Speaker-CoreML/tree/c3cbd83f0c1028cf753b3e3e67639854218206a1) of the 3D-Speaker model from Alibaba DAMO Academy, distributed under the [Apache License 2.0](Shared/Apache-2.0.txt). Used only for local speaker matching.

### Spoken language identification — VoxLingua107

`Shared/VoxLingua107.mlpackage` is an unchanged copy of [Rony Fadel's Core ML conversion](https://huggingface.co/ronyfadel/voxlingua107-coreml/tree/45b2dc580e321f6cf2a4d97f87b3fa6321f23c27) of the [SpeechBrain ECAPA-TDNN model](https://huggingface.co/speechbrain/lang-id-voxlingua107-ecapa), both under the [Apache License 2.0](Shared/Apache-2.0.txt). Xcode compiles the package for the iPhone and Mac apps, not the keyboard or widget. Credit: SpeechBrain (Ravanelli et al.) and the VoxLingua107 dataset (Valk and Alumäe, 2021).

### Local inference

The iPhone and Mac apps link the [llama.cpp b13714 XCFramework](https://github.com/ggml-org/llama.cpp/releases/tag/b13714). Its [build script](https://github.com/ggml-org/llama.cpp/blob/b13714/build-xcframework.sh) combines llama.cpp, ggml, the multimodal library and supporting code. The following notices cover the runtime, including components not used directly by Microphonia.

#### MIT License

- [llama.cpp and ggml](https://github.com/ggml-org/llama.cpp/blob/b13714/LICENSE) — Copyright (c) 2023-2026 The ggml authors
- [ggllm.cpp](https://github.com/cmp-nct/ggllm.cpp/blob/master/LICENSE) — Copyright (c) 2023 https://github.com/cmp-nct. This project includes work that is Copyright (c) 2023 by Georgi Gerganov
- [YaRN](https://github.com/ggml-org/llama.cpp/blob/b13714/ggml/src/ggml-cpu/ops.cpp) — Copyright (c) 2023 Jeffrey Quesnelle and Bowen Peng.
- [llamafile matrix multiplication](https://github.com/ggml-org/llama.cpp/blob/b13714/ggml/src/ggml-cpu/llamafile/sgemm.cpp) — Copyright 2024 Mozilla Foundation
- [FP16](https://github.com/Maratyszcza/FP16/blob/master/LICENSE) — Copyright (c) 2017 Facebook Inc.; Copyright (c) 2017 Georgia Institute of Technology; Copyright 2019 Google LLC
- [Arm optimized routines](https://github.com/ARM-software/optimized-routines/blob/master/LICENSE) — Copyright (c) 1999-2022, Arm Limited. MIT option.
- [rotate-bits](https://github.com/ggml-org/llama.cpp/blob/b13714/vendor/hash/rotate-bits/LICENSE.md) — Copyright (c) 2021 William Casarin <jb55@jb55.com>
- [Wuffs](https://github.com/ggml-org/llama.cpp/blob/b13714/vendor/wuffs/wuffs-v0.4.c) — Copyright 2017 The Wuffs Authors. MIT option.

```text
Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
```

#### [xxHash](https://github.com/ggml-org/llama.cpp/blob/b13714/vendor/hash/xxhash/xxhash.c) — BSD 2-Clause License

```text
Copyright (C) 2012-2023 Yann Collet

Redistribution and use in source and binary forms, with or without
modification, are permitted provided that the following conditions are
met:

   * Redistributions of source code must retain the above copyright
     notice, this list of conditions and the following disclaimer.
   * Redistributions in binary form must reproduce the above
     copyright notice, this list of conditions and the following disclaimer
     in the documentation and/or other materials provided with the
     distribution.

THIS SOFTWARE IS PROVIDED BY THE COPYRIGHT HOLDERS AND CONTRIBUTORS
"AS IS" AND ANY EXPRESS OR IMPLIED WARRANTIES, INCLUDING, BUT NOT
LIMITED TO, THE IMPLIED WARRANTIES OF MERCHANTABILITY AND FITNESS FOR
A PARTICULAR PURPOSE ARE DISCLAIMED. IN NO EVENT SHALL THE COPYRIGHT
OWNER OR CONTRIBUTORS BE LIABLE FOR ANY DIRECT, INDIRECT, INCIDENTAL,
SPECIAL, EXEMPLARY, OR CONSEQUENTIAL DAMAGES (INCLUDING, BUT NOT
LIMITED TO, PROCUREMENT OF SUBSTITUTE GOODS OR SERVICES; LOSS OF USE,
DATA, OR PROFITS; OR BUSINESS INTERRUPTION) HOWEVER CAUSED AND ON ANY
THEORY OF LIABILITY, WHETHER IN CONTRACT, STRICT LIABILITY, OR TORT
(INCLUDING NEGLIGENCE OR OTHERWISE) ARISING IN ANY WAY OUT OF THE USE
OF THIS SOFTWARE, EVEN IF ADVISED OF THE POSSIBILITY OF SUCH DAMAGE.
```

#### [Pillow image resampling](https://github.com/ggml-org/llama.cpp/blob/b13714/tools/mtmd/mtmd-image.cpp) — [MIT-CMU License](https://github.com/python-pillow/Pillow/blob/main/LICENSE)

```text
The Python Imaging Library (PIL) is

    Copyright © 1997-2011 by Secret Labs AB
    Copyright © 1995-2011 by Fredrik Lundh and contributors

Pillow is the friendly PIL fork. It is

    Copyright © 2010 by Jeffrey 'Alex' Clark and contributors

Like PIL, Pillow is licensed under the open source MIT-CMU License:

By obtaining, using, and/or copying this software and/or its associated
documentation, you agree that you have read, understood, and will comply
with the following terms and conditions:

Permission to use, copy, modify and distribute this software and its
documentation for any purpose and without fee is hereby granted,
provided that the above copyright notice appears in all copies, and that
both that copyright notice and this permission notice appear in supporting
documentation, and that the name of Secret Labs AB or the author not be
used in advertising or publicity pertaining to distribution of the software
without specific, written prior permission.

SECRET LABS AB AND THE AUTHOR DISCLAIMS ALL WARRANTIES WITH REGARD TO THIS
SOFTWARE, INCLUDING ALL IMPLIED WARRANTIES OF MERCHANTABILITY AND FITNESS.
IN NO EVENT SHALL SECRET LABS AB OR THE AUTHOR BE LIABLE FOR ANY SPECIAL,
INDIRECT OR CONSEQUENTIAL DAMAGES OR ANY DAMAGES WHATSOEVER RESULTING FROM
LOSS OF USE, DATA OR PROFITS, WHETHER IN AN ACTION OF CONTRACT, NEGLIGENCE
OR OTHER TORTIOUS ACTION, ARISING OUT OF OR IN CONNECTION WITH THE USE OR
PERFORMANCE OF THIS SOFTWARE.
```

Other runtime credits: [miniaudio](https://github.com/ggml-org/llama.cpp/blob/b13714/vendor/miniaudio/miniaudio.h) by David Reid (MIT No Attribution option); [public-domain SHA implementations](https://github.com/ggml-org/llama.cpp/tree/b13714/vendor/hash) by Steve Reid and Igor Pavlov, based in part on work by Wei Dai; [DRY sampler](https://github.com/ggml-org/llama.cpp/pull/9702) based on pi6am's implementation of p-e-w's design.

### iPhone keyboard

`Keyboard/English.txt` is an adaptation of [Google Books English 1-grams](https://storage.googleapis.com/books/ngrams/books/datasetsv3.html), via Peter Norvig's [frequency compilation](https://norvig.com/mayzner.html), filtered with the public-domain ENABLE list. The [attribution, modifications and CC BY 3.0 license links](Keyboard/English-LICENSE.txt) accompany the list in the keyboard extension.

## Separately installed models

### Transcript cleanup — OpenWhispr Text Edit v1

In personal builds, the optional installer fetches unmodified Q4_K_M GGUF files from the OpenWhispr Team on Hugging Face. The Swift integration follows the transcript prompt format documented in the model cards. The iPhone App Store configuration does not offer these downloads. It can ask a separately configured Mac to clean up text. [Microphonia source code](https://github.com/mustafa-boorenie/microphonia-app).

- iPhone: [0.8B model card and attribution](https://huggingface.co/OpenWhispr/openwhispr-text-edit-0.8b-GGUF/blob/10d3c105d746f24f3ea7e18b151fef77ef62a39b/README.md) · [license](https://huggingface.co/OpenWhispr/openwhispr-text-edit-0.8b-GGUF/blob/10d3c105d746f24f3ea7e18b151fef77ef62a39b/LICENSE). Mac can also use a previously installed 0.8B model.
- Mac: [2B model card and attribution](https://huggingface.co/OpenWhispr/openwhispr-text-edit-2b-GGUF/blob/c4bd05d030210d4da0389a15e17e991e0d932c1b/README.md) · [license](https://huggingface.co/OpenWhispr/openwhispr-text-edit-2b-GGUF/blob/c4bd05d030210d4da0389a15e17e991e0d932c1b/LICENSE).

OpenWhispr publishes both models under the [GNU Affero General Public License v3.0](https://www.gnu.org/licenses/agpl-3.0.html). Its model cards call out attribution and source disclosure for redistribution and application or network integrations. Section 13 requires a modified version supporting remote interaction to prominently offer its Corresponding Source to remote users at no charge. Gizmo Labs Inc. (OpenWhispr) also offers separate commercial licensing.

OpenWhispr fine-tuned, preference-optimized, merged and quantized Alibaba Cloud's [Qwen3.5-0.8B](https://huggingface.co/Qwen/Qwen3.5-0.8B) and [Qwen3.5-2B](https://huggingface.co/Qwen/Qwen3.5-2B) ([Apache License 2.0](https://www.apache.org/licenses/LICENSE-2.0)). See the model cards for training-data credits and changes.

### Apple speech and cleanup

Apple supplies and manages the speech transcription assets and Apple Intelligence model through the operating system. They are not part of the third-party downloads above.
