#!/usr/bin/env python3
from pathlib import Path
import json,subprocess
here=Path(__file__).resolve().parent
mpeg=here.parent
repo=mpeg.parent/'Boxedwine/additions'
commands=json.loads((mpeg/'compile-commands.json').read_text())
original=next(c for c in commands if c[-1].endswith('libgstmpeg2dec.so'))
source=Path(next(c for c in original if c.endswith('gstmpeg2dec.c')))
text=source.read_text()
text=text.replace('state = mpeg2_parse (mpeg2dec->decoder);','''state = mpeg2_parse (mpeg2dec->decoder);
    if (bw_mpeg2_error (mpeg2dec->decoder)) {
      GST_ELEMENT_ERROR (mpeg2dec, STREAM, DECODE,
          ("Native MPEG decoder failed"), ("bridge errno %d", bw_mpeg2_error (mpeg2dec->decoder)));
      ret = GST_FLOW_ERROR;
      goto done;
    }''')
text=text.replace('  ret = gst_video_decoder_finish_frame (GST_VIDEO_DECODER (mpeg2dec), frame);','''  /* Includes conversion, downstream synchronization and queuing; not pure videoconvert time. */
  gint64 bw_start = g_get_monotonic_time ();
  ret = gst_video_decoder_finish_frame (GST_VIDEO_DECODER (mpeg2dec), frame);
  gint64 bw_elapsed = g_get_monotonic_time () - bw_start;
  static guint bw_frames;
  static guint64 bw_downstream_us;
  bw_frames++; bw_downstream_us += bw_elapsed;
  if ((bw_frames % 120) == 0)
    g_printerr ("[BW MPEG2 downstream] displayFrames=%u downstreamUs=%" G_GUINT64_FORMAT " lastUs=%" G_GINT64_FORMAT "\\n", bw_frames, bw_downstream_us, bw_elapsed);''')
(here/'gstmpeg2dec.c').write_text(text)
command=original.copy()
command[command.index(str(source))]=str(here/'gstmpeg2dec.c')
command[-1]=str(here/'libgstmpeg2dec.so')
command.extend(['-I'+str(source.parent),'-I'+str(repo/'lib/mpeg2'),'-I'+str(here),'-include',str(here/'redirect.h')])
# Compile bridge separately, without redirect macros (real library is fallback).
compile_bridge=original[:original.index(str(source))]
# The original prefix ends at common flags, before sources/libraries.
compile_bridge=[x for x in compile_bridge if x not in ['-shared']]
compile_bridge.extend(['-I'+str(repo/'lib/mpeg2'),'-I'+str(here),'-c',str(here/'bridge.c'),'-o',str(here/'bridge.o')])
subprocess.run(compile_bridge,check=True)
command.append(str(here/'bridge.o'))
subprocess.run(command,check=True)
(here/'compile-commands.json').write_text(json.dumps([compile_bridge,command],indent=2))
print(here/'libgstmpeg2dec.so')
