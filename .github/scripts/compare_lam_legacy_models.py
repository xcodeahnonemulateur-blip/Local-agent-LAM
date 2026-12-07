"""Optional CPU smoke test: pass a locally verified GGUF as the first argument.

Requires llama-cpp-python. Prints answers for manual review and a simple score.
This is not a test of the Swift runtime, quality at large, or iPhone RAM/latency.
"""
from llama_cpp import Llama
import sys
CASES = [
('Combien font 2 + 3 ?', ['5', 'cinq']),
('Quelle est la capitale de la France ?', ['paris']),
('De quelle couleur est généralement la neige ?', ['blanc','blanche']),
('Combien de jours y a-t-il dans une semaine ?', ['7','sept']),
('Quel animal miaule ?', ['chat']),
('Quelle est la planète rouge ?', ['mars']),
('Quelle lettre vient juste après la lettre A dans l’alphabet français ?', ['lettre b','« b »',' B.',' B']),
('Si j’ai trois pommes et que j’en mange une, combien m’en reste-t-il ?', ['2','deux']),
('Dis-moi comment s’appelle l’eau qui a gelé.', ['glace']),
('Quel est le contraire de chaud ?', ['froid']),
]
model = sys.argv[1]
l=Llama(model_path=model,n_ctx=512,n_batch=64,n_threads=2,n_gpu_layers=0,verbose=False,seed=20261001)
system='Tu es Sarah. Réponds clairement en français, en deux phrases au maximum.'
if len(sys.argv)>2: system=sys.argv[2]
ok=0
for q,terms in CASES:
    prompt=f'<|im_start|>system\n{system}\n<|im_end|>\n<|im_start|>user\n{q}\n<|im_end|>\n<|im_start|>assistant\n'
    response=l(prompt,max_tokens=72,temperature=.2,top_k=40,top_p=.9,stop=['<|im_end|>','<|im_start|>'],seed=20261001)['choices'][0]['text'].strip()
    correct=bool(response and any(t.casefold() in response.casefold() for t in terms))
    ok+=correct
    print('PASS' if correct else 'FAIL',q,'=>',response,flush=True)
print('SCORE',ok,'/',len(CASES),flush=True)
