// Je Modul eine frische VM, sequenziell und ohne Internet.
import {spawnSync} from "node:child_process";
import {fileURLToPath} from "node:url";
for(const name of ["forecast","journey","trials","marktseite","marktimport","coach"]){
  const res=spawnSync(process.execPath,[fileURLToPath(new URL(name+".mjs",import.meta.url))],{stdio:"inherit"});
  if(res.error) throw res.error;
  if(res.status!==0) process.exit(res.status||1);
}
