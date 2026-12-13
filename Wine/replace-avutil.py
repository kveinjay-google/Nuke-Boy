"""Replace an i386 FFmpeg 4.4 libavutil in a *new* development root. Requires pyelftools."""
import argparse,io,zipfile,hashlib,json
from pathlib import Path
from elftools.elf.elffile import ELFFile

member='usr/local/lib/libavutil.so.56.70.100'
def elf(data):
 e=ELFFile(io.BytesIO(data))
 if (e.elfclass,e.little_endian,e.header.e_type,e.header.e_machine)!=(32,True,'ET_DYN','EM_386'):
  raise ValueError('expected i386 ELF shared library')
 d=e.get_section_by_name('.dynamic')
 if [t.soname for t in d.iter_tags('DT_SONAME')]!=['libavutil.so.56']:
  raise ValueError('wrong SONAME')
 syms={s.name for s in e.get_section_by_name('.dynsym').iter_symbols() if s['st_shndx']!='SHN_UNDEF' and s['st_info']['type'] in ('STT_FUNC','STT_OBJECT') and s['st_shndx']!='SHN_ABS'}
 return syms,{t.needed for t in d.iter_tags('DT_NEEDED')}
def sha(b):return hashlib.sha256(b).hexdigest()
def main():
 p=argparse.ArgumentParser(description=__doc__)
 for k in ['original','replacement','output']:p.add_argument(k,type=Path)
 a=p.parse_args()
 new=a.replacement.read_bytes()
 symbols,needed=elf(new)
 expected={}
 with zipfile.ZipFile(a.original) as z:
  if len(set(z.namelist()))!=len(z.infolist()):raise ValueError('duplicate members')
  old=z.read(member)
  missing=elf(old)[0]-symbols
  libs={Path(n).name.removesuffix('.link') for n in z.namelist()}
  if missing or needed-libs:raise ValueError((missing,needed-libs))
  if new==old:raise ValueError('replacement is identical')
  with zipfile.ZipFile(a.output,'x') as out:
   out.comment=z.comment
   for info in z.infolist():
    data=new if info.filename==member else z.read(info)
    expected[info.filename]=sha(data)
    out.writestr(info,data)
 with zipfile.ZipFile(a.output) as z:
  if {n:sha(z.read(n)) for n in z.namelist()}!=expected:raise ValueError('archive check failed')
 print(json.dumps(dict(member=member,original=sha(old),replacement=sha(new),exports=len(symbols),needs=sorted(needed),unchanged=len(expected)-1),indent=2))
if __name__=='__main__':main()
