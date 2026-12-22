#include "Vsimtop.h"
#include "Vsimtop___024root.h"
#include "verilated.h"
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <string>
#include <vector>
// tb bios cart(or -) ovl(or -) ms_end cfgbits(hex) video(hex) misc(hex) prefix every_ms [k@ms:bits ...]
static std::vector<uint8_t> rd(const char*p){std::vector<uint8_t>v;FILE*f=fopen(p,"rb");if(!f){perror(p);exit(1);}int c;while((c=fgetc(f))!=EOF)v.push_back(c);fclose(f);return v;}
int main(int c,char**v){
	Verilated::commandArgs(c,v); auto*t=new Vsimtop; auto*r=t->rootp; t->reset=1; t->joy_pins=63; t->buttons_n=7; t->eval();
	#define S(x) r->simtop__DOT__core__DOT__soc__DOT__##x
	auto&mem=r->simtop__DOT__mem;
	for(int i=0;i<2097152;i++)mem[i]=rand();
	auto put=[&](uint32_t a,uint8_t b){uint16_t&w=mem[a>>1];w=a&1?(w&255)|(b<<8):(w&0xFF00)|b;};
	auto bi=rd(v[1]);for(int i=0;i<8192;i++){put(0x40000+i,bi[i]);put(0x42000+i,bi[i]);}
	uint32_t c4=0;
	if(strcmp(v[2],"-")){auto g=rd(v[2]);c4=1<<16;
		if(g.size()>65536){c4|=1<<17;for(int b=0;b<4;b++)for(int i=0;i<0xC000;i++)put(b*0xC000+i,g[b*65536+i]);}
		else{uint32_t m=0;while(m<g.size()-1)m=m*2+1;c4|=m;for(uint32_t i=0;i<=m;i++)put(i,i<g.size()?g[i]:255);}}
	if(strcmp(v[3],"-")){auto o=rd(v[3]);for(size_t i=0;i<o.size()/2;i++)mem[0x80000+i]=o[2*i]|o[2*i+1]<<8;}
	double end=atof(v[4]);uint32_t cfg=strtoul(v[5],0,16);
	S(vc)=strtoul(v[6],0,16);S(ms)=strtoul(v[7],0,16);double every=atof(v[9]);
	struct K{double t;uint32_t b;};std::vector<K>ks;for(int i=10;i<c;i++){double a;unsigned b;sscanf(v[i],"%lf:%x",&a,&b);ks.push_back({a,b});}
	if(getenv("POS")){int p[4]={0};sscanf(getenv("POS"),"%d,%d,%d,%d",p,p+1,p+2,p+3);uint32_t w=0;for(int i=0;i<4;i++)w|=(uint32_t)(p[i]&127)<<(7*i);S(c7)=w;}
	bool cvga=getenv("VGA")!=0,ph_=0,pv_=0;std::vector<uint8_t>vi;int vx=0,vy=-1,vn=0;double nextv=0;
	S(c1)=cfg&~1u|2;S(c4)=c4;S(c2)=0x00001243;
	t->joy_pins=63;t->buttons_n=7;t->reset=1;t->sd_miso=1;
	double tv=0,pv=((S(vc)&0x4000)&&!(S(ms)&2))?1000/74.25:1000/27.0; double tm=0;const double hm=1000/192.0; long n=0;
	std::vector<uint8_t>img;int w=0,maxw=0,lines=0;bool pde=0,pvs=0;double next=0;int shot=0;bool cap=false; size_t ki=0; int quick=0;
	while(true){
		double nv=tv+pv/2; double nm=tm+hm;
		if(nm<=nv){tm=nm;n++;t->clk_mem=n&1; if(n&1)t->clk_sys=((n>>1)&3)<2; }
		else{tv=nv;t->clk_vid=!t->clk_vid;}
		t->eval();
		double ms=(tm<tv?tm:tv)/1e6;
		if((n&1023)==0){
			if(ms>0.02)t->reset=0;
			if(ms>0.3&&quick==0){quick=1;S(c1)=cfg|1;}
			if(ms>208&&quick==1){quick=2;S(c1)=cfg&~3u;}
			if(ms>208.3&&quick==2){quick=3;S(c1)=(cfg&~2u)|1;}
			while(ki<ks.size()&&ks[ki].t<ms){S(c8)=ks[ki].b;ki++;}
			if(ms>end)break;
		}
		if(nm>nv&&t->clk_vid&&r->simtop__DOT__pe){
			bool de=r->simtop__DOT__pde,vs=r->simtop__DOT__pvs;
			if(vs&&!pvs){
				if(cap&&lines>10){char fn[200];sprintf(fn,"%s_%04d.ppm",v[8],(int)ms);FILE*f=fopen(fn,"wb");fprintf(f,"P6 %d %d 255\n",maxw,lines);fwrite(img.data(),1,(size_t)maxw*lines*3,f);fclose(f);
					printf("%s %dx%d frames %u queue %u merged %u shown %u\n",fn,maxw,lines,S(st2)&255,r->simtop__DOT__qmax,r->simtop__DOT__merged,r->simtop__DOT__shown);fflush(stdout);}
				cap=ms>=next&&every>0;if(cap)next=ms+every;img.clear();lines=0;w=0;}
			if(de&&cap){uint32_t p=r->simtop__DOT__prgb;img.push_back(p>>16);img.push_back(p>>8);img.push_back(p);w++;}
			if(!de&&pde){if(w){maxw=w;lines++;}w=0;}
			pde=de;pvs=vs;
			if(cvga){bool hh=r->simtop__DOT__vh,vv=r->simtop__DOT__vv;           // the connector's raster, from its syncs
				if(hh&&!ph_){vy++;vx=0;if(vv&&!pv_){
					if(vi.size()&&ms>=nextv){char fn[200];sprintf(fn,"%s_vga_%04d.ppm",v[8],(int)ms);FILE*f=fopen(fn,"wb");fprintf(f,"P6 858 %d 255\n",vy);fwrite(vi.data(),1,858L*vy*3,f);fclose(f);printf("%s lines %d\n",fn,vy);nextv=ms+every;}
					vy=0;vi.assign(858*400*3,0);} pv_=vv;}
				if(vi.size()&&vy<400&&vx<858){uint32_t p=r->simtop__DOT__vrgb;uint8_t*q=&vi[(vy*858+vx)*3];q[0]=p>>16;q[1]=p>>8;q[2]=p;}
				vx++;ph_=hh;}
		}
	}
	printf("end: status %08x frames %u, syncs moved %u\n",S(st1),S(st2),r->simtop__DOT__vbad);
	return 0;}
