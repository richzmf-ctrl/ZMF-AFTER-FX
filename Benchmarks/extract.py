"""Offline benchmark tool; requires ffmpeg/ffprobe, numpy and scipy."""
import sys, json, subprocess
from pathlib import Path
import numpy as np
from scipy import signal, ndimage as ndi

def decode(path, *args):
    return subprocess.check_output(['ffmpeg','-loglevel','error','-i',path,*args,'pipe:1'])

def frames(path):
    meta=json.loads(subprocess.check_output(['ffprobe','-loglevel','error','-select_streams','v:0',
        '-show_entries','stream=duration,width,height:frame=best_effort_timestamp_time','-of','json',path]))
    t=np.array([float(f['best_effort_timestamp_time']) for f in meta['frames']])
    s=meta['streams'][0]
    ratio=s['width']/s['height']
    w,h=96,round(96/ratio)
    rgb=np.frombuffer(decode(path,'-vf',f'scale={w}:{h}:flags=area','-vsync','0',
        '-pix_fmt','rgb24','-f','rawvideo'),np.uint8).reshape(len(t),h,w,3).astype('f')/255
    return t,ratio,float(s['duration']),rgb

def stats(rgb):
    l=rgb@np.array([.299,.587,.114],dtype='f')
    avg=lambda x:x.mean((1,2))
    props=dict(light=avg(l),chroma=avg(np.ptp(rgb,axis=3)),
        warmth=avg(rgb[:,:,:,0]-rgb[:,:,:,2]),
        contrast=l.std((1,2)),sharp=avg(abs(np.diff(l,axis=2))))
    delta=np.r_[0,abs(np.diff(rgb,axis=0)).mean((1,2,3))]
    return l,props,delta

def rhythm(path,d):
    audio=np.frombuffer(decode(path,'-vn','-ac','1','-ar','16000','-f','f32le'),'<f4')
    audio=np.pad(audio,(0,max(0,round(d*16000)-len(audio))))[:round(d*16000)]
    _,t,X=signal.stft(audio,16000,nperseg=1024,noverlap=864)
    flux=np.maximum(0,np.diff(np.log1p(200*abs(X)),axis=1)).sum(axis=0)
    peaks=signal.find_peaks(flux,distance=11,prominence=np.percentile(flux,70))[0]
    ac=signal.correlate(flux-flux.mean(),flux-flux.mean())[len(flux)-1:]
    best=sorted(signal.find_peaks(ac[32:101])[0]+32,key=lambda i:-ac[i])[:3]
    rms=np.array([np.mean(x*x)**.5 for x in np.array_split(audio,round(d*20))])
    print('tempo candidates',[(round(6000/int(i),1),round(float(ac[i]/ac[0]),2)) for i in best],
          'last RMS > -60 dB',np.where(rms>.001)[0][-1]/20)
    return dict(beats=[round(float(t[i+1]),2) for i in peaks if t[i+1]<d],
                wave=[round(float(i),4) for i in rms/rms.max()],bpm=round(6000/int(best[0]),1))

def register(a,b):
    # Differential flow on central 80%, translation + isotropic expansion + spin.
    h,w=a.shape
    y,x=np.indices(a.shape)
    x=x-w/2; y=y-h/2
    sl=np.s_[10:-10:2,10:-10:2]
    gy,gx=np.gradient((a+b)/2)
    design=np.stack([c[sl].flatten() for c in (gx*w,gy*h,gx*x+gy*y,gy*x-gx*y)],axis=1)
    target=(a-b)[sl].flatten()
    v=np.linalg.lstsq(design,target,rcond=.02)[0]
    residual=target-design@v
    if np.std(a)<.04 or np.linalg.norm(residual)>.95*np.linalg.norm(target):
        return np.zeros(4)
    return np.clip(v,-.05,.05)

def run(n,path):
    t,r,d,c=frames(path); l,s,b=stats(c)
    outro=[400,None,1177][n-1]
    peaks=signal.find_peaks(b,height=[.15,.125,.175][n-1],distance=4)[0]
    starts=set(peaks)|{0}
    if n==2:
        starts.update([79,134,434])
    if n==3:
        # Merge strobe peaks and mark lower-contrast card replacements.
        starts={i for i in starts if i>3 and not 556<=i<=591 and i<1143}
        starts.update([0,590,1143])
        starts.update(i+j for i in (189,231,270) for j in (0,587))
    if outro:
        starts.add(outro)
    cuts=sorted(starts)
    shots=[]
    l=ndi.gaussian_filter(l,(0,1.2,1.2))
    for start,end in zip(cuts,cuts[1:]+[len(t)]):
        motion=np.zeros(4)
        samples=[]
        for i in range(start,end):
            if i>start:
                motion+=register(l[i-1],l[i])
            if (i-start)%3==0 or i==end-1 or b[i]>.18 or (i+1<end and b[i+1]>.18):
                x,y,z,a=motion
                row=dict(time=t[i],face=0,x=x,y=y,scale=np.exp(z),rotation=np.rad2deg(a),
                         **{k:v[i] for k,v in s.items()})
                samples.append({k:round(float(v),6) for k,v in row.items()})
        shots.append(dict(start=t[start],score=round(float(b[start]),5),samples=samples,text='',tx=0,ty=0))
    first,count = [(3,9),(1,11),(0,15)][n-1]
    for i in range(first,first+count):
        shots[i+count]['repeatOf'] = shots[i]['start']
    dna=dict(duration=d,ratio=r,fps=30,shots=shots,rhythm=rhythm(path,d))
    if outro:
        dna.update(outro=t[outro])
    Path(f'0{n}.editdna').write_text(json.dumps(dna,separators=(',',':'),allow_nan=False))
    print(n,'frames',len(t),'samples',sum(len(i['samples']) for i in shots),'onsets',len(dna['rhythm']['beats']),
          'shots',len(cuts),'cuts',list(map(int,cuts)))
    for k,mask in [('dark',s['light']<.035),('white',s['light']>.9),('gray',(s['chroma']<.025)&(s['light']>.1))]:
        runs=np.where(np.diff(np.r_[False,mask,False]))[0].reshape(-1,2)
        print(k,[(int(i),int(j)) for i,j in runs if j-i>=2])
    lag,start,end=[(111,142,251),(300,79,379),(587,4,556)][n-1]
    print('repeat lag',lag,'MAD',np.abs(c[start:end]-c[start+lag:end+lag]).mean())

if __name__=='__main__':
    for n,p in enumerate(sys.argv[1:],1):
        run(n,p)
