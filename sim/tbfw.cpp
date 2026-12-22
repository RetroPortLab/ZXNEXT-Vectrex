// the whole core with its firmware, and an SD card (an image file; writes kept in memory, saved at the end)
#include "Vsimtop.h"
#include "Vsimtop___024root.h"
#include "verilated.h"
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <vector>
#include <deque>
struct Card{ std::vector<uint8_t>img; int bit=0; uint8_t in=0,out=0xFF; std::deque<uint8_t>q; std::vector<uint8_t>cmdb; bool app=false; int wr=-1; std::vector<uint8_t>wb; long multi=-1; int rds=0,wrs=0;
	static uint16_t crc(const uint8_t*p,int n){uint16_t c=0;while(n--){c^=*p++<<8;for(int i=0;i<8;i++)c=c&0x8000?c<<1^0x1021:c<<1;}return c;}
	void block(uint32_t l){rds++;q.push_back(0xFF);q.push_back(0xFE);const uint8_t*p=&img[(size_t)l*512];for(int i=0;i<512;i++)q.push_back(p[i]);uint16_t c=crc(p,512);q.push_back(c>>8);q.push_back(c);}
	void byte(uint8_t b){
		if(wr>=0){ if(wb.empty()&&b!=0xFE)return; wb.push_back(b); if(wb.size()==515){memcpy(&img[(size_t)wr*512],&wb[1],512);wrs++;q.push_back(0x05);q.push_back(0);q.push_back(0);wr=-1;wb.clear();} return;}
		if(cmdb.empty()&&(b&0xC0)!=0x40)return; cmdb.push_back(b); if(cmdb.size()<6)return;
		int c=cmdb[0]&63;uint32_t a=cmdb[1]<<24|cmdb[2]<<16|cmdb[3]<<8|cmdb[4];cmdb.clear(); q.clear(); multi=-1; q.push_back(0xFF);
		switch(c){case 0:q.push_back(1);break;case 8:for(int v:{1,0,0,1,0xAA})q.push_back(v);break;case 55:q.push_back(1);break;case 41:q.push_back(0);break;
		case 58:for(int v:{0,0xC0,0xFF,0x80,0})q.push_back(v);break;case 17:q.push_back(0);block(a);break;case 18:q.push_back(0);block(a);multi=a+1;break;
		case 12:q.push_back(0xFF);q.push_back(0);break;case 24:q.push_back(0);wr=a;wb.clear();break;default:q.push_back(0);} }
	void rise(bool mosi){in=in<<1|mosi;if(++bit==8){bit=0;byte(in);}}
	void fall(){ if(bit==0){ if(q.empty()&&multi>=0){block(multi++);} if(!q.empty()){out=q.front();q.pop_front();}else out=0xFF;} else out<<=1; }
	bool miso(){return out>>7;}
};
int main(int c,char**v){ // tbfw img end_ms prefix every_ms from_ms [btn@: t:b(1 drive 2 nmi 4 reset) or t:Jxx pad pins]
	auto*t=new Vsimtop;auto*r=t->rootp;t->reset=1;t->joy_pins=63;t->buttons_n=7;t->sd_miso=1;t->eval();
	auto&mem=r->simtop__DOT__mem;for(int i=0;i<2097152;i++)mem[i]=rand();
	Card sd;{FILE*f=fopen(v[1],"rb");fseek(f,0,2);sd.img.resize(ftell(f));fseek(f,0,0);if(!fread(sd.img.data(),1,sd.img.size(),f))return 1;fclose(f);}
	double end=atof(v[2]),every=atof(v[4]),next=atof(v[5]);
	struct K{double t;char k;unsigned b;};std::vector<K>ks;for(int i=6;i<c;i++){K k;sscanf(v[i],"%lf:%c%x",&k.t,&k.k,&k.b);ks.push_back(k);}size_t ki=0;
	double tv=0,tm=0;const double hm=1000/192.0;long n=0;bool sk=0,pde=0,pvs=0,cap=false;std::vector<uint8_t>img;int w=0,maxw=0,lines=0;int post=-1;unsigned pins=0;
	while(true){
		bool m7=r->simtop__DOT__core__DOT__video__DOT__m720; double pv=m7?1000/74.25:1000/27.0;
		double nv=tv+pv/2,nm=tm+hm;
		if(nm<=nv){tm=nm;n++;t->clk_mem=n&1;if(n&1)t->clk_sys=((n>>1)&3)<2;}else{tv=nv;t->clk_vid=!t->clk_vid;}
		// a stick: a port's pins while it is selected (port 1: sel 1)
		t->joy_pins=t->joy_sel?63&~pins:63;
		t->eval();
		if(t->sd_sclk!=sk){sk=t->sd_sclk;if(!t->sd_cs_n){if(sk)sd.rise(t->sd_mosi);else sd.fall();}t->sd_miso=t->sd_cs_n?1:sd.miso();}
		if(t->sd_cs_n){sd.bit=0;sd.cmdb.clear();}
		double ms=(tm<tv?tm:tv)/1e6;
		if((n&255)==0){if(ms>0.02)t->reset=0;
			int p=r->simtop__DOT__dpost;if(p!=post&&(p<0x80||post<0x80)){printf("%.1f ms post %02x reads %d\n",ms,p,sd.rds);post=p;fflush(stdout);}
			while(ki<ks.size()&&ks[ki].t<ms){if(ks[ki].k=='B')t->buttons_n=7&~ks[ki].b;else pins=ks[ki].b;ki++;}
			if(ms>end)break;}
		if(nm>nv&&t->clk_vid&&r->simtop__DOT__pe){bool de=r->simtop__DOT__pde,vs=r->simtop__DOT__pvs;
			if(vs&&!pvs){if(cap&&lines>10){char fn[200];sprintf(fn,"%s_%05d.ppm",v[3],(int)ms);FILE*f=fopen(fn,"wb");fprintf(f,"P6 %d %d 255\n",maxw,lines);fwrite(img.data(),1,(size_t)maxw*lines*3,f);fclose(f);
				printf("%s %dx%d reads %d writes %d cfg %08x cart %08x st %08x\n",fn,maxw,lines,sd.rds,sd.wrs,r->simtop__DOT__core__DOT__cfg,r->simtop__DOT__core__DOT__cfg4,r->simtop__DOT__dst);fflush(stdout);}
				cap=ms>=next;if(cap)next=ms+every;img.clear();lines=0;w=0;}
			if(de&&cap){uint32_t p=r->simtop__DOT__prgb;img.push_back(p>>16);img.push_back(p>>8);img.push_back(p);w++;}
			if(!de&&pde){if(w){maxw=w;lines++;}w=0;}pde=de;pvs=vs;}
	}
	char fn[200];sprintf(fn,"%s.img",v[3]);FILE*f=fopen(fn,"wb");fwrite(sd.img.data(),1,sd.img.size(),f);fclose(f);return 0;}
