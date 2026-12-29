#!/bin/zsh
# Verificación independiente de un clip: códec, resolución, FPS por marcas de tiempo y fotogramas duplicados.
# La detección de duplicados (mpdecimate) exige una escena en movimiento.
# Uso: scripts/verify-clip.sh video.mov [fps_esperados]
set -euo pipefail
file=$1; expected=${2:-120}
ffprobe -v error -select_streams v:0 -show_entries stream=codec_name,width,height,r_frame_rate,avg_frame_rate -of default=noprint_wrappers=1 "$file"
ffprobe -v error -select_streams v:0 -show_entries packet=pts_time -of csv=p=0 "$file" | tr -d ',' | sort -n |
  awk -v nominal="$expected" 'NR==1{first=$1} NR>1{gap=($1-prev)*nominal; if (gap>1.5) dropped+=int(gap+0.5)-1} {prev=$1}
    END{fps=(NR-1)/(prev-first); printf "frames=%d\neffective_fps=%.3f\ndropped=%d\n", NR, fps, dropped+0
        exit (fps < nominal-0.1 || fps > nominal+0.1 || dropped > 0)}' && ok=0 || ok=1
total=$(ffprobe -v error -select_streams v:0 -count_packets -show_entries stream=nb_read_packets -of csv=p=0 "$file" | tr -d ',')
unique=$(ffmpeg -nostdin -v info -i "$file" -vf 'mpdecimate,showinfo=checksum=0' -fps_mode passthrough -an -f null - 2>&1 | grep -c 'pts_time:' || true)
echo "unique_frames=$unique of $total"
(( unique * 10 >= total * 9 )) || { echo "duplicados: más del 10 % de los fotogramas se repiten"; ok=1; }
[[ $ok == 0 ]] && echo "RESULTADO: OK" || { echo "RESULTADO: FALLA"; exit 1; }
