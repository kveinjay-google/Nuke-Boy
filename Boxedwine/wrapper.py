from pathlib import Path
import sys
if sys.argv[1]=='prepare':
    p=Path('source/emulation/cpu/wasm/jitWasmCodeGen.cpp')
    lines=p.read_bytes().splitlines(keepends=True)
    keep=[line for line in lines if b'globalThis.nukeDiagnosticJitAdmission' not in line]
    assert len(lines)-len(keep)==2
    p.write_bytes(b''.join(keep))
elif sys.argv[1]=='finish':
    p=Path('Build/Jit/boxedwine.js')
    s=p.read_bytes()
    guard=b'if(globalThis.nukeDiagnosticJitAdmission&&!globalThis.nukeDiagnosticJitAdmission(size))return -2;'
    for signature in (b'boxedwine_wasm_instantiate_impl(bytes,size,importFns,importCount){', b'boxedwine_wasm_instantiate_runtime_batch_impl(bytes,size,importFns,importCount,entryCount,outputSlots){'):
        assert s.count(signature)==1
        s=s.replace(signature,signature+guard)
    p.write_bytes(s)
else:
    raise SystemExit('expected prepare or finish')
