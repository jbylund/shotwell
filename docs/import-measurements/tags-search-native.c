// tq DB REPS WORD [WORD...]: seeds from substring match on Tag.kw, one query (V3), rows into a hash set per word.
#include <sqlite3.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <stdint.h>
#include <time.h>
static double now(void){struct timespec t;clock_gettime(CLOCK_MONOTONIC,&t);return t.tv_sec*1e3+t.tv_nsec/1e6;}
typedef struct {uint64_t *t; size_t mask, n;} Set;
static void set_init(Set *s, int bits){s->mask=((size_t)1<<bits)-1;s->t=calloc(s->mask+1,8);s->n=0;}
static void set_add(Set *s, uint64_t k){k+=1;size_t i=(k*0x9E3779B97F4A7C15ULL)>>20&s->mask;
  while(s->t[i]){if(s->t[i]==k)return;i=(i+1)&s->mask;}s->t[i]=k;s->n++;}
#define CHK(x) do{int r=(x);if(r!=SQLITE_OK&&r!=SQLITE_DONE&&r!=SQLITE_ROW){fprintf(stderr,"sqlite %d at %d: %s\n",r,__LINE__,sqlite3_errmsg(db));exit(1);}}while(0)
int main(int argc,char**argv){
  sqlite3 *db; int reps=atoi(argv[2]); int nw=argc-3;
  CHK(sqlite3_open_v2(argv[1],&db,SQLITE_OPEN_READONLY,NULL));
  CHK(sqlite3_exec(db,"create temp table seed(w integer, id integer)",0,0,0));
  sqlite3_stmt *st; CHK(sqlite3_prepare_v2(db,"select id,kw from Tag",-1,&st,0));
  sqlite3_stmt *ins; CHK(sqlite3_prepare_v2(db,"insert into seed values (?,?)",-1,&ins,0));
  int nseed=0;
  double t0=now();
  while(sqlite3_step(st)==SQLITE_ROW){const char*kw=(const char*)sqlite3_column_text(st,1);
    for(int w=0;w<nw;w++) if(strstr(kw,argv[3+w])){sqlite3_bind_int(ins,1,w);sqlite3_bind_int64(ins,2,sqlite3_column_int64(st,0));sqlite3_step(ins);sqlite3_reset(ins);nseed++;}}
  double tmatch=now()-t0;
  sqlite3_stmt *q; CHK(sqlite3_prepare_v2(db,
   "WITH RECURSIVE sub(w, id) AS (SELECT w, id FROM seed UNION SELECT sub.w, Tag.id FROM Tag JOIN sub ON Tag.parent_id = sub.id) "
   "SELECT sub.w, m.media_type, m.media_id FROM sub CROSS JOIN TagMembership m ON m.tag_id = sub.id",-1,&q,0));
  printf("search '"); for(int w=0;w<nw;w++)printf(w?" %s":"%s",argv[3+w]); printf("': seeds %d, match+seed insert %.2f ms\n",nseed,tmatch);
  double best_step=1e9,best_set=1e9,med[64]; long rows=0; size_t nin=0;
  for(int r=0;r<reps;r++){
    double a=now(); rows=0;
    while(sqlite3_step(q)==SQLITE_ROW){rows+= sqlite3_column_int64(q,2)&1;} // step + read one column
    sqlite3_reset(q); double step=now()-a;
    a=now(); Set *S=malloc(nw*sizeof(Set)); for(int w=0;w<nw;w++)set_init(&S[w],22);
    long n=0;
    while(sqlite3_step(q)==SQLITE_ROW){int w=sqlite3_column_int(q,0);
      uint64_t k=((uint64_t)sqlite3_column_int(q,1)<<62)|(uint64_t)sqlite3_column_int64(q,2); set_add(&S[w],k);n++;}
    sqlite3_reset(q); double setb=now()-a; nin=0; for(int w=0;w<nw;w++){nin+=S[w].n;free(S[w].t);} free(S);
    if(step<best_step)best_step=step; if(setb<best_set)best_set=setb; med[r]=setb; rows=n;
  }
  for(int i=0;i<reps;i++)for(int j=i+1;j<reps;j++)if(med[j]<med[i]){double t=med[i];med[i]=med[j];med[j]=t;}
  printf("   rows delivered %ld, distinct (word,photo) %zu\n   step only (best) %.1f ms;  step + hash sets: best %.1f / median %.1f ms\n",rows,nin,best_step,best_set,med[reps/2]);
  return 0;}
