#!/bin/sh
# usage: tile.sh out.png in1.png in2.png ...  (each scaled to 300 px wide, labelled with its file name)
out=$1; shift; args=""; f=""; n=0
for i in "$@"; do lab=$(basename "$i" .png | sed 's/_draft//; s/:/-/g'); args="$args -i $i"; f="$f[$n:v]scale=300:-1,drawtext=fontfile=C\\\\:/Windows/Fonts/arialbd.ttf:text='$lab':x=3:y=3:fontsize=12:fontcolor=yellow:box=1:boxcolor=black[v$n];"; n=$((n+1)); done
st=""; for k in $(seq 0 $((n-1))); do st="$st[v$k]"; done
ffmpeg -hide_banner -loglevel error -y $args -filter_complex "${f}${st}hstack=inputs=$n" "$out"
