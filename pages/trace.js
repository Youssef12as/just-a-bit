"use strict";

// Coordinates are in pixels of the historical 4716 x 1855 Phase 1 colored datapath PNG.
// Pre-recorded teaching traces only (not an arbitrary-code browser simulator).
const views = {
  all:[0,0,4716,1855], fetch:[520,470,3500,845], front:[100,300,860,1000],
  id:[880,380,735,760], ex:[1530,625,990,510], forwarding:[1520,220,1050,925],
  ex2:[2300,610,930,520], mem:[3145,580,991,565], out:[4030,580,686,555],
  wb:[1260,590,3210,825], load:[1530,580,2920,725], branch:[145,65,2840,1205],
  irq:[0,1400,2330,455]
};
const blocks = {
  PC:[584,516,55,86], IF_ID:[898,638,45,476], CU:[1280,390,179,156],
  RF:[1313,732,126,286], ID_EX1:[1553,637,46,477], A_mux:[1948,765,67,129],
  B_mux:[1753,871,66,128], Imm_mux:[1877,909,52,97], Input_mux:[2057,862,52,98],
  ALU:[2133,745,108,212], In:[1992,902,46,50], CCR:[2330,744,51,88],
  Shadow_CCR:[2264,701,52,57], FWD:[2266,330,285,106], HDU:[1640,84,288,107],
  EX1_EX2:[2453,628,46,486], EX2_adder:[2692,936,72,95], SP:[2919,892,44,33],
  EX2_MEM:[3165,629,45,485], RAM:[3778,752,206,207], MEM_WB:[4063,613,46,496],
  WB_mux:[4363,752,45,108], OUT:[4583,924,86,86], Predictor:[813,674,77,79],
  Recovery_mux:[268,669,96,52], FSM:[1972,1464,207,207], Branch_logic:[2770,680,185,145]
};
const wires = {
  fetchAddress:"M 637 558 H 686 V 1197 H 3516 V 947 H 3549 V 902 H 3604 M 3646 927 H 3714 V 922 H 3780",
  fetchReply:"M 3881 956 V 987 H 3826 V 1247 H 736 V 877 H 899",
  opcode:"M 940 797 H 1206 V 467 H 1283",
  ra:"M 940 825 H 1314 M 1437 826 H 1554",
  rb:"M 940 898 H 1081 V 925 H 1314 M 1437 971 H 1554",
  immediate:"M 1527 1115 V 1058 H 1555",
  a:"M 1597 797 H 1949 M 2012 829 H 2074 V 798 H 2134",
  aluControl:"M 1597 758 H 2014 M 2071 740 V 746 M 2096 721 H 2187 V 765",
  b:"M 1597 896 H 1755 M 1816 935 H 1879 M 1926 958 H 1986 V 890 H 2058 M 2106 912 H 2134",
  bNormalTap:"M 1597 896 H 1755",
  immB:"M 1597 1057 H 1716 V 1020 H 1745 M 1827 1019 H 1866 V 972 H 1879 M 1926 958 H 1986 V 890 H 2058 M 2106 912 H 2134",
  input:"M 2036 926 H 2058 M 2106 912 H 2134",
  aluResult:"M 2238 851 H 2376 V 960 H 2455",
  exResult:"M 2496 960 H 2516 V 1037 H 3166",
  exDst:"M 2496 1069 H 3166",
  offsetEX1:"M 1597 1057 H 1716 V 1020 H 1745 M 1827 1019 H 2455",
  offsetEX2:"M 2496 1018 H 2694",
  addressAdd:"M 2496 960 H 2694 M 2762 988 H 3116 V 888 H 3166",
  addressMEM:"M 3208 889 H 3304 M 3352 922 H 3416 V 902 H 3466 M 3508 927 H 3558 V 902 H 3604 M 3646 927 H 3714 V 922 H 3780",
  storeB:"M 1816 935 H 1846 V 1049 H 2455",
  storeBEx2:"M 2496 1053 H 3126 V 923 H 3166",
  storeBMem:"M 3208 765 H 3304 V 758 H 3399 M 3446 780 H 3549 M 3596 800 H 3780",
  retWord:"M 3208 802 H 3399 M 3446 780 H 3549 M 3596 800 H 3780",
  stackAddr:"M 2960 909 H 3067 M 3110 896 H 3126 V 888 H 3166",
  stackRead:"M 2960 909 H 2976 V 877 H 2982 M 3025 877 H 3067",
  stackSelect:"M 3415 947 H 3466 M 3508 927 H 3558 V 902 H 3604 M 3646 927 H 3714 V 922 H 3780",
  memRead:"M 3208 679 H 3931 V 754",
  memWrite:"M 3208 685 H 3841 V 714 M 3832 737 V 754",
  loadReply:"M 3881 956 V 987 H 4016 V 778 H 4066",
  wbLoad:"M 4106 779 H 4364",
  memResult:"M 3208 1026 H 4016 V 968 H 4066",
  memDst:"M 3208 1077 H 4066",
  wbAlu:"M 4106 830 H 4364",
  wbRf:"M 4406 805 H 4455 V 1181 H 1346 V 1016",
  rfWE:"M 1406 1016 V 1307 H 4714 V 642 H 4106",
  outData:"M 4106 967 H 4585",
  outEnable:"M 4176 634 V 1022 H 4626 V 1009",
  ids:"M 1597 875 H 1756 V 267 H 2378 V 331 M 1597 857 H 1736 V 237 H 2409 V 331",
  aEx2:"M 1889 815 H 1949 M 2012 829 H 2074 V 798 H 2134",
  aWb:"M 1892 868 H 1949 M 2012 829 H 2074 V 798 H 2134",
  bMem:"M 1692 946 H 1755",
  fa:"M 2268 357 H 1982 V 782",
  fb:"M 2268 407 H 1786 V 888",
  flags:"M 2238 851 H 2257 V 771 H 2275 M 2311 787 H 2332",
  flagMask:"M 1597 758 H 1941 V 657 H 2355 V 710 M 2363 731 V 747",
  carrySet:"M 1597 758 H 1966 V 667 H 2337 V 747",
  predict:"M 736 712 H 815 M 852 677 V 307 H 230 V 488 M 136 545 H 206 M 253 526 H 341 M 386 545 H 499 M 545 568 H 585",
  resolveZ:"M 2496 798 H 2728 V 729 H 2774",
  resolveN:"M 2496 818 H 2710 V 779 H 2774",
  resolveC:"M 2496 837 H 2668 V 819 H 2774",
  oldNext:"M 2666 1100 V 1230 H 294 V 721 M 316 672 V 569 H 340 M 386 545 H 499 M 545 568 H 585",
  oldTarget:"M 2578 1018 V 1217 H 337 V 721 M 316 672 V 569 H 340 M 386 545 H 499 M 545 568 H 585",
  pcReply:"M 3881 956 V 1438 H 456 V 587 H 499 M 545 568 H 585",
  vectorAddr:"M 2177 1517 H 3546 V 953 H 3604 M 3646 927 H 3714 V 922 H 3780",
  restore:"M 2266 730 H 2247 V 798 H 2275 M 2311 787 H 2332"
};
const fixes = {
  branchNext:"M 796 516 H 874 V 1107 H 899 M 942 1115 H 1554",
  branchValid:"M 2935 681 H 2990 V 150 H 1925",
  wbTag:"M 4106 1068 H 4137 V 1357 H 1276 V 974 H 1313",
  wbGate:"M 4107 651 H 4189 V 1042 H 4627 V 1010",
  ramOwner:"M 3690 922 V 1004 H 3881 M 3881 987 H 4006 V 764 H 4065",
  bundle:"M 1597 655 H 2185 V 645 H 2455 M 1597 690 H 2200 V 678 H 2455 M 1597 720 H 2215 V 705 H 2455",
  immZero:"M 1662 1057 H 1725 V 1042 H 1866 V 971 H 1879",
  flagCommit:"M 2475 609 H 2398 V 695 H 2371 V 712",
  swap:"M 4106 1068 H 4142 V 1357 H 1276 V 974 H 1313",
  irqDrain:"M 469 1555 H 655 V 1430 H 2016 V 1465",
  irqPush:"M 2176 1498 H 2510 V 1450 H 3550 V 800",
  restoreGate:"M 3881 988 H 3785 V 1408 H 2292 V 801"
};

const traces = [];
const step = (stage, title, detail, signals, view, boxes, paths=[], proposals=[]) =>
  ({stage,title,detail,signals,view,boxes,paths,proposals});
const word = value => (value >>> 0).toString(16).toUpperCase().padStart(8,"0");
const instruction = (op, asm, fields={}) => ({op,asm,...fields});
function header({op,rd=0,a=0,b=0,idx=0}) {
  return word((op << 27) | (rd << 24) | (a << 21) | (b << 18) | (idx << 17));
}
function fetchSteps(ins, pc=0x100) {
  const hasExt = ins.ext !== undefined;
  return [
    step("IF","Request the instruction header","PC selects the fetch address. The synchronous RAM returns the word one cycle later.",["PC = 0x"+pc.toString(16)],"fetch",["PC","RAM"],["fetchAddress"]),
    step("IF","Receive the header",hasExt ? "Keep the opcode word and request its extension. Decode waits until the two words are paired." : "Route the fetch response to IF/ID and capture the opcode word at the end of this cycle.",hasExt ? ["RAM_q = 0x"+header(ins),"extension address = 0x"+(pc+1).toString(16)] : ["RAM_q = 0x"+header(ins)],"fetch",["RAM","IF_ID"],hasExt ? ["fetchReply","fetchAddress"] : ["fetchReply"]),
    ...(hasExt ? [step("IF","Receive the extension","Word 1 stays in IF/ID. Decode it with the matching RAM_q extension and capture Imm directly in ID/EX1 at issue.",["RAM_q = 0x"+word(ins.ext),"fall-through = 0x"+(pc+2).toString(16)],"fetch",["RAM","IF_ID"],["fetchReply"])] : [])
  ];
}
function decode(ins, detail, signals=[], uses="", showImm=ins.ext!==undefined) {
  return step("ID","Decode "+ins.asm,detail,signals,"id",["IF_ID","CU","ID_EX1",...(uses?["RF"]:[])],["opcode",...(uses.includes("A")?["ra"]:[]),...(uses.includes("B")?["rb"]:[]),...(showImm?["immediate"]:[])]);
}
function ex2Pass(result,dest) {
  return step("EX2","Advance the result","Carry the value and its destination through EX2/MEM.",[result,dest],"ex2",["EX1_EX2","EX2_MEM"],["exResult","exDst"]);
}
function memPass(result,dest) {
  return step("MEM","Advance to writeback","The operation does not need a data-memory request. Carry the value and destination into MEM/WB.",[result,dest,"data RAM request = 0"],"mem",["EX2_MEM","MEM_WB"],["memResult","memDst"]);
}
function wb(result,dest,isLoad=false) {
  return step("WB","Commit the register write","Select the "+(isLoad?"RAM_q response":"ALU result")+" and write the destination carried by this instruction, once it is valid and advances.",[dest,result,"RF.WE = 1","WBDataSel = "+(isLoad?0:1)],"wb",["MEM_WB","WB_mux","RF"],[...(isLoad?["loadReply","wbLoad"]:["wbAlu"]),"wbRf","rfWE"],["wbTag"]);
}
function add(title,ins,initial,steps,all=[ins],pc=0x100) {
  const encoding=all.flatMap(x=>[header(x),...(x.ext===undefined?[]:[word(x.ext)])]);
  traces.push({title,program:all.map(x=>x.asm),instructions:all,initial,encoding:encoding.length ? "Words @ 0x"+pc.toString(16)+": "+encoding.join(" · "):"",steps});
}
function alu(ins,{name,value,uses="",flags="",initial,execute,note="",proposals=[]}) {
  const dest="Rd = R"+ins.rd, result="Y = 0x"+word(value);
  const path=[...(uses.includes("A")?["a"]:[]),...(uses.includes("B")?["b"]:[]),
    ...(ins.ext!==undefined?["immB"]:[]),...(name==="IN"?["input"]:[]),"aluControl","aluResult",...(flags?["flags","flagMask"]:[])];
  add(name,ins,initial,[...fetchSteps(ins),
    decode(ins,"Capture the operands, operation, and destination in ID/EX1.",["UseA = "+Number(uses.includes("A")),"UseB = "+Number(uses.includes("B")),"RegWr = 1"],uses),
    step("EX1","Execute "+name,execute,[result,...(flags?[flags,flags.includes("C unchanged")?"CCR EN[C:N:Z] = 011":"CCR EN[C:N:Z] = 111"]:[])],"ex",["ID_EX1","ALU","EX1_EX2",...(name==="IN"?["In","Input_mux"]:[]),...(flags?["CCR"]:[])],path,[...(flags?["flagCommit"]:[]),...proposals]),
    ex2Pass(result,dest),memPass(result,dest),wb(result,dest)]);
  if(note) traces.at(-1).initial+=" "+note;
}

const add1=instruction(8,"ADD R1, R2, R3",{rd:1,a:2,b:3});
const sub=instruction(9,"SUB R4, R1, R5",{rd:4,a:1,b:5});
const and=instruction(10,"AND R6, R7, R0",{rd:6,a:7,b:0});
add("ADD → SUB with forwarding",add1,"R1 = 3, R2 = 7, R3 = 5, R5 = 2, R7 = 6, R0 = 3. Expected R1 = 12, R4 = 10, R6 = 2.",[
  ...fetchSteps(add1),
  decode(add1,"Read 7 and 5. Fetch requested SUB in cycle 2. In this cycle it captures SUB and requests AND.",["A = 7","B = 5","Rd = R1","ALU_Op = 000"],"AB"),
  step("EX1 + ID","ADD produces 12 while ID reads SUB","EX1/EX2 captures 12. The register file can still return old R1 = 3 for SUB. The register ID for SUB is captured with its operands.",["EX1: ADD","ID: SUB","7 + 5 = 12","Z = 0, N = 0, C = 0","CCR EN[C:N:Z] = 111"],"ex",["ID_EX1","ALU","EX1_EX2","CCR"],["a","b","aluControl","aluResult","flags","flagMask"],["flagCommit"]),
  step("EX2 + EX1 + ID","Forward the newest R1 to SUB","Compare the saved SUB source ID from ID/EX1 to the ADD destination. A mux input 1 supplies 12. B gets 2. AND in ID uses R7. SUB carry uses unsigned no-borrow (C = 1 when A ≥ B).",["EX1: SUB","ID: AND","FA = 01","FB = 00","12 − 2 = 10","Z = 0, N = 0, C = 1 (no borrow)","CCR EN[C:N:Z] = 111"],"forwarding",["FWD","ID_EX1","A_mux","ALU","EX1_EX2","CCR"],["ids","fa","aEx2","b","aluControl","aluResult","flags","flagMask"],["flagCommit"]),
  step("EX2 + EX1","SUB advances while AND produces 2","Pass 10 downstream as the SUB result. AND uses independent R7 and R0 inputs and preserves carry.",["EX2: SUB","EX1: AND","6 AND 3 = 2","Z = 0, N = 0, C unchanged","CCR EN[C:N:Z] = 011"],"ex",["ID_EX1","ALU","EX1_EX2","CCR"],["a","b","aluControl","aluResult","flags","flagMask"],["flagCommit"]),
  wb("write data = 12","Rd = R1"),
  wb("write data = 10","Rd = R4"),
  wb("write data = 2","Rd = R6")
],[add1,sub,and]);
traces.at(-1).steps[1]=step("IF","Receive ADD and request SUB","Capture ADD in IF/ID while requesting the next header at 0x101.",["RAM_q = 0x414C0000","next request = 0x101"],"fetch",["RAM","IF_ID","PC"],["fetchReply","fetchAddress"]);

const store=instruction(0x17,"STD R2, 4(R3)",{a:3,b:2,ext:4});
const load=instruction(0x16,"LDD R1, 4(R3)",{rd:1,a:3,ext:4});
const use=instruction(8,"ADD R4, R1, R5",{rd:4,a:1,b:5});
function addressSteps(ins,isStore) {
  return [...fetchSteps(ins),
    decode(ins,isStore?"A reads base R3. B reads store data R2. The assembly lists the data register first.":"A reads base R3 and the WB destination is R1. The second instruction word supplies the offset.",isStore?["A = 20","B = 99","MemWrite = 1","RegWr = 0"]:["A = 20","Rd = R1","MemRead = 1"],isStore?"AB":"A"),
    step("EX1","Pass the base and offset to EX2","Use PASS_A to place 20 in ALURes. Forward the offset separately. For STD the store value comes from B before the immediate mux.",["ALURes = 20","offset = 4","CCR write = 0",...(isStore?["store data = 99"]:[])],"ex",["ID_EX1","ALU","EX1_EX2"],["a","aluResult","offsetEX1",...(isStore?["bNormalTap","storeB"]:[])]),
    step("EX2","Calculate the effective address","The EX2 adder adds the base and offset. The effective address is 24."+(isStore?"":" Keep the dependent ADD in IF/ID and inject a bubble into ID/EX1."),["20 + 4 = 24",...(isStore?["store data = 99"]:["load ready = 0","hold ADD"])],"ex2",["EX1_EX2","EX2_adder","EX2_MEM"],["addressAdd","offsetEX2",...(isStore?["storeBEx2"]:[])])];
}
add("STD stores 99",store,"R3 = 20 and R2 = 99. Expected M[24] = 99.",[
  ...addressSteps(store,true),
  step("MEM","Store 99 at address 24","Choose EX2Res for the address and the forwarded B value for the write port. The accepted write takes priority over instruction fetch.",["address = 0x018","write data = 99","MemWrite = 1"],"mem",["EX2_MEM","RAM"],["addressMEM","storeBMem","memWrite"]),
  step("WB","No register write","STD completes at the RAM write. Keep the register write enable low.",["RF.WE = 0","M[24] = 99"],"wb",["MEM_WB","RF"])
]);
add("LDD → dependent ADD",load,"R3 = 20, M[24] = 99, R1 = 3, R5 = 2. Fetch requests ADD alongside the offset response and captures its header while decoding LDD. Expected R1 = 99 and R4 = 101.",[
  ...addressSteps(load,false),
  step("MEM","Request M[24] and hold ADD","LDD owns the RAM port. Carry its destination and read ownership into the response cycle. Issue ADD from ID as the load request is granted, so its next EX1 cycle sees the WB reply. Otherwise keep ADD in IF/ID.",["address = 0x018","owner = LDD","MemRead = 1","issue ADD on grant"],"mem",["EX2_MEM","RAM","MEM_WB"],["addressMEM","memRead","memDst"],["ramOwner"]),
  step("WB + EX1","Forward RAM_q directly to ADD","WB selects 99 directly from RAM_q and forwarding selects input 3 for ADD's operand A. ADD uses 2 for B and produces 101, updating Z, N and C in EX1.",["WB data = 99","R1 = 99 at edge","FA = 11","99 + 2 = 101","Z = 0, N = 0, C = 0","CCR EN[C:N:Z] = 111"],"load",["MEM_WB","WB_mux","A_mux","ALU","CCR"],["loadReply","wbLoad","aWb","b","aluControl","aluResult","flags","flagMask","wbRf","rfWE"],["flagCommit","wbTag"]),
  ex2Pass("Y = 101","Rd = R4"),memPass("Y = 101","Rd = R4"),wb("write data = 101","Rd = R4")
],[load,use]);

const makeStoreValue=instruction(8,"ADD R2, R4, R5",{rd:2,a:4,b:5});
add("ADD forwards to STD store data",makeStoreValue,"R2 starts at 3. R4 = 60, R5 = 39, and R3 = 20. Expected M[24] = 99, not 3.",[
  fetchSteps(makeStoreValue)[0],
  step("IF","Receive ADD and request the STD header","Capture ADD while requesting the next header at 0x101.",["RAM_q = 0x42940000","next request = 0x101"],"fetch",["RAM","IF_ID","PC"],["fetchReply","fetchAddress"]),
  decode(makeStoreValue,"Read R4 and R5. In parallel Fetch captures the STD header and requests its extension at 0x102.",["A = 60","B = 39"],"AB"),
  step("EX1 + IF","ADD produces 99 while the offset arrives","EX1/EX2 captures the ADD value and CCR updates. The front end pairs STD with offset 4. STD enters ID next cycle.",["Y = 99","Rd = R2","STD offset = 4","Z = 0, N = 0, C = 0","CCR EN[C:N:Z] = 111"],"ex",["ID_EX1","ALU","EX1_EX2","CCR"],["a","b","aluControl","aluResult","flags","flagMask"],["flagCommit"]),
  decode(store,"Read base R3 and data register R2. ADD is now in EX2, so the register file can still return old R2 = 3. Carry the source ID R2 with the operands.",["A = 20","old B = 3","b_id = R2","MemWrite = 1"],"AB"),
  step("EX1 + MEM","Forward 99 from EX2/MEM to the store-data path","By this cycle ADD is in MEM. The store selects B input 2, taps the forwarded value before immediate selection, and carries 99 along with base 20 and offset 4.",["FB = 10","store data = 99","base = 20","offset = 4","CCR write = 0"],"forwarding",["ID_EX1","B_mux","FWD","ALU","EX1_EX2"],["ids","fb","bMem","storeB","a","aluControl","aluResult","offsetEX1"]),
  addressSteps(store,true).at(-1),
  step("MEM","Commit the store write","Only the valid accepted store asserts write-enable. Address 24 receives the forwarded 99.",["MemWrite = 1","address = 24","write data = 99"],"mem",["EX2_MEM","RAM"],["addressMEM","storeBMem","memWrite"])
],[makeStoreValue,store]);

const out=instruction(6,"OUT R3",{a:3});
add("OUT writes the output port",out,"R3 = 37. Expect exactly one output update to 37.",[
  ...fetchSteps(out),decode(out,"Read A. Set PASS_A and carry is_OUT to WB.",["A = 37","ALU_Op = 110","RegWr = 0"],"A"),
  step("EX1","Pass A through the ALU","Pass the selected A operand into EX1/EX2.",["A = 37","Y = 37"],"ex",["ID_EX1","ALU","EX1_EX2"],["a","aluResult"]),
  step("EX2","Advance the output value","Carry the result and OUT control bit to MEM.",["ALURes = 37","is_OUT = 1"],"ex2",["EX1_EX2","EX2_MEM"],["exResult"]),
  step("MEM","Advance to WB","OUT needs no RAM data request.",["ALURes = 37","is_OUT = 1"],"mem",["EX2_MEM","MEM_WB"],["memResult"]),
  step("WB","Update OUT once","The colored schematic already shows out-enable. Qualify it with a valid advancing OUT in WB.",["OUT_D = 37","OUT_EN = WB.valid AND WB.advance AND WB.is_OUT","RF.WE = 0"],"out",["MEM_WB","OUT"],["outData","outEnable"],["wbGate"])
]);
alu(instruction(0x13,"LDM R2, 0xFFFF",{rd:2,ext:0xFFFF}),{
  name:"LDM",
  value:0x0000FFFF,
  initial:"R2 receives 0x0000FFFF under final Release 012–014 RTL (LDM zero-extends Imm[15:0]; IADD remains sign-extended).",
  execute:"Zero-extend the 16-bit immediate on B to 0x0000FFFF and use PASS_B. Note: the historical Phase 1 drawing shows a shared SignExtend block; final RTL zero-extends LDM and sign-extends IADD.",
  proposals:["immZero"]
});

function branch(op,name,flag,flagValue,predicted,conditional=true) {
  const ins=instruction(op,name+" 0x120",{ext:0x120});
  const target=0x120, sequential=0x102;
  const taken=!conditional || flagValue===1;
  const redirect=taken!==predicted;
  const next=(taken?target:sequential).toString(16);
  const [req,hdr,ext]=fetchSteps(ins);
  add(name+(conditional?(redirect?" · misprediction":" · correct prediction"):" · immediate jump"),ins,
    (conditional?flag+" = "+flagValue+". ":"")+"Prediction = "+(predicted?"taken (optional dynamic predictor)":"not taken (static default)")+". Expected next instruction address 0x"+next+".",[
    req,hdr,
    step("IF","Predict after the extension arrives","The extension supplies 0x120. Keep both the target and sequential 0x102 with the branch, in case recovery needs either one.",["target = 0x120","fall-through = 0x102","predicted next = 0x"+(predicted?"120":"102")],"all",["RAM","IF_ID","PC","Predictor"],predicted?["fetchReply","predict"]:["fetchReply"],["branchNext"]),
    decode(ins,conditional?"Decode the condition and carry the associated prediction.":"Decode the unconditional JMP path.",[conditional?"condition = "+flag:"unconditional = 1","RegWr = 0"]),
    step("EX1","Carry the branch metadata","Keep the prediction, target and fall-through associated with this branch through stalls and flushes.",["branch valid = 1","fall-through = 0x102"],"ex",["ID_EX1","EX1_EX2"],[],["bundle"]),
    step("EX2",redirect?"Correct a wrong prediction":"Confirm the chosen path",
      (conditional?"Evaluate "+flag+" = "+flagValue+". ":"")+(redirect?"Select the saved "+(taken?"target":"fall-through")+" and kill younger wrong-path work, including outstanding fetch responses.":"Keep the predicted address and do not flush.")+(conditional&&taken?" Clear only the tested flag on commit.":""),
      ["actual taken = "+Number(taken),"recover = "+Number(redirect),"next architectural address = 0x"+next,...(conditional?[flag+" after = "+(taken?0:flagValue)]:[])],
      redirect?"branch":"ex2",["EX1_EX2","Branch_logic",...(redirect?["Recovery_mux","PC","HDU"]:[]),...(conditional?["CCR"]:[])],
      [...(conditional?["resolve"+flag]:[]),...(redirect?[taken?"oldTarget":"oldNext"]:[])],["branchValid",...(conditional&&taken?["flagCommit"]:[])]),
    ...(redirect?[step("IF","Fetch on the corrected path","The next accepted instruction request uses the corrected address 0x"+next+".",["next instruction = 0x"+next],"fetch",["PC","RAM"],["fetchAddress"])]:[])
  ]);
}
branch(0x18,"JZ","Z",0,false);
branch(0x18,"JZ","Z",1,false);
branch(0x18,"JZ","Z",0,true);
branch(0x19,"JN","N",1,false);
branch(0x1A,"JC","C",1,false);
branch(0x1C,"JMP","",0,true,false);

alu(instruction(7,"MOV R4, R2",{rd:4,a:2}),{name:"MOV",value:42,uses:"A",initial:"R2 = 42. Expected R4 = 42 and CCR unchanged.",execute:"PASS_A copies R2 through the ALU."});
alu(instruction(3,"NOT R2",{rd:2,a:2}),{name:"NOT",value:0,uses:"A",flags:"Z = 1, N = 0, C unchanged",initial:"R2 = 0xFFFFFFFF. Expected R2 = 0.",execute:"Invert all 32 operand bits. Qualify Z and N writes and preserve C."});
alu(instruction(4,"INC R2",{rd:2,a:2}),{name:"INC",value:0,uses:"A",flags:"Z = 1, N = 0, C = 1",initial:"R2 = 0xFFFFFFFF. Expected wrap to zero with carry.",execute:"Use the ADD operation with B forced to zero and carry-in one. The 33-bit sum is 0x100000000."});
alu(instruction(5,"IN R2",{rd:2}),{name:"IN",value:0x12345678,initial:"Keep the external input stable at 0x12345678 during EX1. Expected R2 = 0x12345678.",execute:"The colored drawing places In_Port on an input mux before SrcB. Select In_Port and PASS_B so the sampled value advances as an ALU result."});
alu(instruction(0x12,"IADD R4, R2, 5",{rd:4,a:2,ext:5}),{name:"IADD",value:12,uses:"A",flags:"Z = 0, N = 0, C = 0",initial:"R2 = 7. IADD sign-extends its 16-bit immediate (e.g., 0xFFFF adds -1). Expected R4 = 12.",execute:"A supplies R2, B selects the sign-extended immediate, and ADD computes 7 + 5."});
alu(instruction(0x14,"SHR R2, 1",{rd:2,a:2,ext:1}),{name:"SHR",value:0x40000000,uses:"A",flags:"Z = 0, N = 0, C = 1",initial:"R2 = 0x80000001. Logical right shift with carry from the last bit shifted out; counts ≥ 32 force Y = 0 and C = 0.",execute:"Decode ALU_Op = 100. Shift right one, fill the high bit with zero, and take carry from old bit 0."});
alu(instruction(0x15,"SHL R2, 1",{rd:2,a:2,ext:1}),{name:"SHL",value:2,uses:"A",flags:"Z = 0, N = 0, C = 1",initial:"R2 = 0x80000001. Expected R2 = 2. Counts ≥ 32 force Y = 0 and C = 0.",execute:"Decode ALU_Op = 101. Shift left one, fill the low bit with zero, and take carry from old bit 31."});

const cmp=instruction(0x0B,"CMP R2, R3",{rd:2,a:2,b:3});
function noWriteTail(reason) {
  return [
    step("EX2","Advance control","The instruction has no further register result.",["RegWr = 0"],"ex2",["EX1_EX2","EX2_MEM"]),
    step("MEM","Pass without accessing RAM",reason,["MemRead = 0","MemWrite = 0"],"mem",["EX2_MEM","MEM_WB"]),
    step("WB","Retire without a register write",reason,["RF.WE = 0"],"wb",["MEM_WB","RF"])
  ];
}
add("CMP updates flags",cmp,"R2 = R3 = 9. Unsigned no-borrow carry: C = 1 iff A ≥ B.",[
  ...fetchSteps(cmp),decode(cmp,"Read the two operands and select SUB with register writes disabled.",["A = 9","B = 9","ALU_Op = 001","RegWr = 0"],"AB"),
  step("EX1","Subtract for flags","Compute 9 − 9. The result is used for CCR only. Gate the CCR update against invalid or killed work.",["Y = 0","Z = 1","N = 0","C = 1 (no borrow)","CCR EN[C:N:Z] = 111"],"ex",["ID_EX1","ALU","CCR"],["a","b","aluControl","flags","flagMask"],["flagCommit"]),
  ...noWriteTail("CMP already updated the flags in EX1.")
]);
const setc=instruction(2,"SETC");
add("SETC changes carry only",setc,"Start with Z = 1, N = 0, C = 0. Expected Z = 1, N = 0, C = 1.",[
  ...fetchSteps(setc),decode(setc,"Decode the flag-only operation.",["SetC = 1","RegWr = 0","UseA = 0","UseB = 0"]),
  step("EX1","Set C and preserve Z and N","Use the dedicated SetC control, qualified by valid and advance. The ALU-to-CCR data path is not used.",["SetC = 1","C = 1","Z = 1","N = 0"],"ex",["ID_EX1","CCR"],["carrySet"],["flagCommit"]),
  ...noWriteTail("SETC already set the carry flag in EX1.")
]);
const nop=instruction(0,"NOP");
add("NOP",nop,"Starting PC = 0x100. The next sequential instruction is at 0x101.",[
  ...fetchSteps(nop),decode(nop,"Emit no side-effect enables. NOP can advance as a valid instruction.",["RegWr = 0","MemWrite = 0","CCR.WE = 0","OUT_EN = 0"]),
  step("EX1","Advance NOP","Pass the valid bit without an ALU or CCR side effect.",["CCR.WE = 0"],"ex",["ID_EX1","EX1_EX2"]),
  ...noWriteTail("NOP has no data side effects. Sequential fetch continues at 0x101.")
]);
const hlt=instruction(1,"HLT");
add("HLT",hlt,"Place HLT after any older instructions you expect to complete. Reset releases halt.",[
  ...fetchSteps(hlt),decode(hlt,"Recognize halt and stop admitting younger instructions. Let already-accepted older instructions finish.",["halt pending = 1"],""),
  step("Commit","Latch the halted state","Once older work has committed, block fetch and architectural writes until reset.",["halted = 1","fetch accept = 0","younger writes = 0"],"all",["HDU","PC","MEM_WB"],[],["wbGate"])
]);

const swap=instruction(0x0C,"SWAP R2, R3",{rd:2,a:2,b:3});
add("SWAP with two issued steps",swap,"R2 = 11, R3 = 22. Expected R2 = 22 and R3 = 11. The back end keeps advancing.",[
  ...fetchSteps(swap),
  decode(swap,"Issue step 0 with PASS_B and select R2 as Rdst before ID/EX1. Keep SWAP in IF/ID for the second issue.",["Step = 0","Rdst = R2","old B = 22"],"AB"),
  step("EX1 + ID","Execute step 0 and issue step 1","Step 0 passes 22. Issue step 1 with PASS_A and select R3 as Rdst before ID/EX1.",["Step 0 Y = 22","Step 1 Rdst = R3"],"ex",["ID_EX1","B_mux","ALU","EX1_EX2"],["b","aluResult"],["swap"]),
  step("EX2 + EX1","Protect the original R2 on step 1","Block forwarding from the preceding SWAP step to its own step 1. Use the original R2 value, 11, for PASS_A.",["Step 1 A = 11","Step 0 forwarding blocked"],"forwarding",["ID_EX1","A_mux","EX1_EX2","ALU"],["a","aluResult"],["swap"]),
  step("MEM + EX2","Advance both register results","Step 0 advances through MEM while step 1 advances through EX2.",["Step 0 Y = 22","Step 1 Y = 11"],"all",["EX1_EX2","EX2_MEM","MEM_WB"],["exResult","memResult"]),
  wb("write data = 22","Rd = R2"),
  wb("write data = 11","Rd = R3")
]);

function stackAddress(push) {
  return step("EX2",push?"Select the current SP":"Calculate SP + 1",
    push?"Use the current SP as the write address. Update SP only when the write is accepted.":"Use the incremented SP as the read address. Update SP once for the accepted stack operation.",
    [push?"stack address = SP":"stack address = SP + 1"],"ex2",["EX1_EX2","SP","EX2_MEM"],["stackAddr",...(push?[]:["stackRead"])]);
}
function stackRequest(push,address,detail,signals,paths=[]) {
  return step("MEM",(push?"Write stack word at ":"Request stack word at ")+address,detail,signals,"mem",["EX2_MEM","RAM"],["stackSelect",push?"memWrite":"memRead",...paths],push?[]:["ramOwner"]);
}
function controlDelay(ins,detail) {
  return step("EX1","Carry "+ins.asm.split(" ")[0]+" control",detail,["instruction valid = 1"],"ex",["ID_EX1","EX1_EX2"],[],["bundle"]);
}
const push=instruction(0x0D,"PUSH R2",{b:2});
const pop=instruction(0x0E,"POP R4",{rd:4});
add("PUSH then POP",push,"Initially SP = 0xFFF and R2 = 42. This trace serializes stack requests. POP starts after the push is accepted, with fetch paused during the stack write.",[
  ...fetchSteps(push),
  decode(push,"Read the source from port B.",["B = 42","MemWrite = 1"],"B"),
  step("EX1","Carry the pushed value","Capture 42 on the forwarded B path before the immediate mux.",["store data = 42"],"ex",["B_mux","EX1_EX2"],["bNormalTap","storeB"]),
  stackAddress(true),
  stackRequest(true,"0xFFF","Write 42 at the old SP, then decrement SP once.",["M[0xFFF] = 42","SP = 0xFFE after write"],["storeBMem"]),
  ...fetchSteps(pop,0x101),
  decode(pop,"Carry destination R4 and the stack-read controls.",["Rd = R4","MemRead = 1","RegWr = 1"]),
  controlDelay(pop,"POP does not require an ALU result."),
  stackAddress(false),
  stackRequest(false,"0xFFF","Use incremented SP and remember that POP owns this read and will write R4.",["owner = POP","SP = 0xFFF","read address = 0xFFF"]),
  wb("write data = 42","Rd = R4",true)
],[push,pop]);

const call=instruction(0x1D,"CALL 0x120",{ext:0x120});
add("CALL pushes the return address",call,"Initially SP = 0xFFF. The opcode is at 0x100, its extension is at 0x101, and the return address is 0x102.",[
  ...fetchSteps(call),
  decode(call,"Identify CALL as an unconditional control transfer that also pushes a return address.",["target = 0x120","return word = 0x102","MemWrite = 1"]),
  controlDelay(call,"Carry the target and address after both words (header_pc + 2 = 0x102)."),
  stackAddress(true),
  stackRequest(true,"0xFFF","Select the saved return word on the RAM write-data mux. Decrement SP once and select the call target for subsequent Fetch.",["M[0xFFF] = 0x102","SP = 0xFFE","next PC = 0x120"],["retWord"]),
  step("IF","Fetch the first subroutine instruction","The next fetch uses 0x120.",["PC = 0x120"],"fetch",["PC","RAM"],["fetchAddress"])
]);
function returnTrace(isInterrupt) {
  const ins=isInterrupt?instruction(0x10,"RTI"):instruction(0x0F,"RET");
  const name=isInterrupt?"RTI":"RET";
  add(name,ins,"Start with SP = 0xFFE and M[0xFFF] = 0x102."+(isInterrupt?" Shadow CCR (Z,N,C) = (1,0,1).":""),[
    ...fetchSteps(ins),
    decode(ins,"Stop younger work from committing while the return target is unresolved.",["MemRead = 1","RegWr = 0"]),
    controlDelay(ins,"Carry the return type to the stack request and response logic."),
    stackAddress(false),
    stackRequest(false,"0xFFF","Increment SP once and tag the accepted read as "+name+".",["owner = "+name,"SP = 0xFFF"]),
    step("Reply","Load the returned PC",isInterrupt?"When the matching RTI response is valid, load the PC and restore the saved flags. An ordinary RET has no flag restore.":"When the matching RET response is valid, load the PC. Leave CCR alone.",
      ["PC = 0x102","RF.WE = 0",...(isInterrupt?["Z,N,C = 1,0,1"]:["CCR unchanged"])],"all",
      ["RAM","PC",...(isInterrupt?["Shadow_CCR","CCR"]:[])],["pcReply",...(isInterrupt?["restore"]:[])],["ramOwner",...(isInterrupt?["restoreGate"]:[])])
  ],[ins],0x120);
}
returnTrace(false);
returnTrace(true);

const swint=instruction(0x11,"INT 1",{idx:1});
add("INT 1 enters the software handler",swint,"SP = 0xFFF, M[3] = 0x180, CCR (Z,N,C) = (1,0,1). INT is one word, so the saved resume address is 0x101.",[
  ...fetchSteps(swint),
  decode(swint,"Decode INT and retain index bit 17 with the accepted instruction. Stop younger work at the boundary and let older operations complete.",["idx = 1","vector address = 1 + 2 = 3","resume = 0x101"]),
  step("Entry","Save resume address and flags","After older work completes, save CCR and push 0x101. On an accepted write, SP decreases once. Hold younger work until the redirect.",["M[0xFFF] = 0x101","SP = 0xFFE","shadow Z,N,C = 1,0,1"],"all",["FSM","SP","Shadow_CCR","RAM"],[],["irqDrain","irqPush"]),
  step("Vector read","Send RAM address 3","The previous write and this read require separate accepted requests on the single RAM port.",["read address = 3","owner = SW_INT"],"all",["FSM","RAM"],["vectorAddr"],["ramOwner"]),
  step("Reply","Load the handler PC","Use the contents returned for the vector request to set PC.",["RAM_q = 0x180","PC = 0x180"],"all",["RAM","PC"],["pcReply"],["ramOwner"])
]);
add("Hardware interrupt and reset vectors",null,"Hardware IRQ example. After already admitted instructions finish, the next architectural PC is 0x105, SP = 0xFFF, and M[1] = 0x170. Reset example uses M[0] = 0x100.",[
  step("IRQ pending","Drain already admitted instructions","Stop accepting new instructions and finish older work. If a branch resolves during the drain, save its corrected resume address.",["resume PC = 0x105"],"all",["HDU","FSM","PC"],[],["irqDrain"]),
  step("Push","Save the resume PC","Use the accepted stack write to store the resume PC and decrement SP once. Preserve CCR for RTI.",["M[0xFFF] = 0x105","SP = 0xFFE"],"all",["SP","FSM","RAM","Shadow_CCR"],[],["irqPush"]),
  step("Vector read","Request M[1]","The hardware interrupt uses vector address 1.",["owner = HW_IRQ","address = 1"],"all",["FSM","RAM"],["vectorAddr"],["ramOwner"]),
  step("Reply","Load PC from the hardware vector","Wait for the tagged read response before changing PC.",["RAM_q = 0x170","PC = 0x170"],"all",["RAM","PC"],["pcReply"],["ramOwner"]),
  step("Reset example","Request M[0] after reset","Start a separate reset sequence. Invalidate old in-flight responses, clear R0–R7 via the 8-bit valid mask, and reset SP to 0xFFF. Reset uses address 0 and skips stack push.",["owner = RESET","address = 0","SP = 0xFFF"],"all",["FSM","RAM","SP"],["vectorAddr"],["ramOwner"]),
  step("Reply","Start from the reset vector","Load the PC only when the reset read finishes.",["RAM_q = 0x100","PC = 0x100"],"all",["RAM","PC"],["pcReply"],["ramOwner"])
],[]);

add("Schematic review · proposed fixes",null,"Click through each finding from Phase 1 review. Dashed orange overlays identify paths updated or confirmed in Phase 2 RTL.",[
  step("Branch","Check recovery metadata for both outcomes","The corrected address mux has Old PC+1 and Old Imm. Save the address after both words alongside the prediction and target so recovery selects fall-through after a false taken prediction and target after a false not-taken prediction.",["JZ at 0x100","target word at 0x101","fall-through = 0x102"],"branch",["Recovery_mux","IF_ID","PC","EX1_EX2"],["oldNext","oldTarget"],["branchNext","branchValid"]),
  step("RAM","Tag each accepted read through its response","Register the 2-bit read owner at request acceptance (FSM > MEM > IF) and gate fetch, load WB, and PC redirects on the matching response.",["IF / EXT / LOAD / RETURN / VECTOR","read_valid follows accepted request"],"all",["RAM","IF_ID","MEM_WB","PC"],["fetchReply","loadReply","pcReply"],["ramOwner"]),
  step("Decode","Verify the control bundles move together","Pack EX2, MEM, and WB controls through a 2:1 flush mux so an LDD keeps both MemRead and RegWr intact.",["LDD: WB.RegWr = 1","LDD: MEM.MemRead = 1"],"ex",["ID_EX1","EX1_EX2"],[],["bundle"]),
  step("WB","Select the destination from the committing instruction","Drive RF WriteAddr from MEM/WB.Rdst and select SWAP destinations before ID/EX1.",["normal write: WB.Rd","swap writes: saved IDs","RF.WE = WB.valid AND RegWr"],"wb",["RF","MEM_WB"],["memDst","rfWE"],["wbTag","swap"]),
  step("Flags","Qualify CCR updates against killed work","Suppress younger EX1 flag writes on an older redirect; apply per-bit priority RTI restore > surviving EX1 write > EX2 branch clear.",["older redirect cancels younger flag write","RTI restore only on matching reply"],"ex2",["CCR","EX1_EX2","Branch_logic"],["flags","flagMask"],["flagCommit"]),
  step("Immediate","Zero-extend LDM, keep IADD signed","The historical Phase 1 drawing shows a shared SignExtend block. Final RTL (Release 012–014) zero-extends LDM (0xFFFF → 0x0000FFFF) while keeping IADD sign-extended (0xFFFF → -1).",["LDM R2, 0xFFFF → 0x0000FFFF","IADD R4, R2, 0xFFFF → R2 − 1"],"ex",["ID_EX1","Imm_mux","ALU"],["immB"],["immZero"]),
  step("OUT","Qualify output-port latching in WB","Keep the held top-level OUT register updated only on a valid committed OUT instruction.",["OUT_EN = WB.valid AND WB.is_OUT"],"out",["MEM_WB","OUT"],["outEnable","outData"],["wbGate"]),
  step("Interrupt","Sequence drain, push, vector request and reply","Separate stack push from vector read across consecutive RAM cycles; reset selects M[0] and skips stack push.",["HW IRQ: M[1]","software INT: M[2 + idx]","reset: M[0]"],"all",["FSM","SP","RAM","PC"],["vectorAddr","pcReply"],["irqDrain","irqPush","ramOwner"])
],[]);

const get = id => document.getElementById(id);
const sheet = get("sheet");
const board = get("board");
const svgNs = "http://www.w3.org/2000/svg";
function svgNode(tag, attrs) {
  const el = document.createElementNS(svgNs, tag);
  Object.entries(attrs).forEach(([key, value]) => el.setAttribute(key, value));
  return el;
}
const layer = svgNode("g", { id: "trace-layer", "pointer-events": "none" });
sheet.append(layer);

const SCHEMATIC_W = 4716;
const SCHEMATIC_H = 1855;
let exampleIndex = 0;
let cycle = 0;
let full = false;
let activeSelector = "example"; // "instruction" | "example"
let activeMnemonic = "";
let baseView = [...views.all];
let curView = [...views.all];

const label = id => id.replaceAll("_", "/");

function clampView(vx, vy, vw, vh) {
  const minW = 360;
  const maxW = SCHEMATIC_W;
  const cw = Math.max(minW, Math.min(maxW, vw));
  const ch = cw * (vh / vw);
  const maxX = Math.max(0, SCHEMATIC_W - cw);
  const maxY = Math.max(0, SCHEMATIC_H - ch);
  return [
    Math.max(-cw * 0.15, Math.min(maxX + cw * 0.15, vx)),
    Math.max(-ch * 0.15, Math.min(maxY + ch * 0.15, vy)),
    cw,
    ch,
  ];
}

function applyViewBox() {
  sheet.setAttribute("viewBox", curView.map(v => Number(v.toFixed(1))).join(" "));
  // Keep block labels readable across zoom levels
  const fontSize = Math.max(15, curView[2] / 112);
  layer.querySelectorAll("text").forEach(t => t.setAttribute("font-size", fontSize.toFixed(1)));
}

function zoomBy(factor, clientX = null, clientY = null) {
  const rect = sheet.getBoundingClientRect();
  let relX = 0.5;
  let relY = 0.5;
  if (clientX !== null && clientY !== null && rect.width > 0 && rect.height > 0) {
    relX = Math.max(0, Math.min(1, (clientX - rect.left) / rect.width));
    relY = Math.max(0, Math.min(1, (clientY - rect.top) / rect.height));
  }
  const [vx, vy, vw, vh] = curView;
  const newW = Math.max(360, Math.min(SCHEMATIC_W, vw * factor));
  const newH = newW * (vh / vw);
  const nx = vx + (vw - newW) * relX;
  const ny = vy + (vh - newH) * relY;
  curView = clampView(nx, ny, newW, newH);
  applyViewBox();
}

function resetViewToCurrent() {
  const current = traces[exampleIndex].steps[cycle];
  baseView = [...(full ? views.all : views[current.view])];
  curView = [...baseView];
  applyViewBox();
}

function draw(current) {
  baseView = [...(full ? views.all : views[current.view])];
  curView = [...baseView];
  layer.replaceChildren();
  for (const id of current.paths) layer.append(svgNode("path", { d: wires[id] }));
  for (const id of current.proposals) layer.append(svgNode("path", { d: fixes[id], class: "proposal" }));
  for (const id of current.boxes) {
    const [x, y, width, height] = blocks[id];
    layer.append(svgNode("rect", { x, y, width, height, rx: 5 }));
    const text = svgNode("text", { x: x + width / 2, y: y - 10, "font-size": Math.max(15, curView[2] / 112) });
    text.textContent = label(id);
    layer.append(text);
  }
  applyViewBox();
}

function fillCode(id, values) {
  const el = get(id);
  if (!el) return;
  el.replaceChildren(...values.map(value => {
    const item = document.createElement("code");
    item.textContent = value;
    return item;
  }));
}

function shortSummary(detail) {
  const firstSentence = detail.split(/(?<=\.)\s+/)[0] || detail;
  return firstSentence.length > 135 ? firstSentence.slice(0, 132).trimEnd() + "…" : firstSentence;
}

function syncSelectorState() {
  const focusSel = get("focusOpcode");
  const exSel = get("examples");
  if (activeSelector === "instruction" && activeMnemonic) {
    focusSel.value = activeMnemonic;
    focusSel.dataset.active = "true";
    exSel.value = "";
    exSel.dataset.active = "false";
  } else {
    focusSel.value = "";
    focusSel.dataset.active = "false";
    exSel.value = String(exampleIndex);
    exSel.dataset.active = "true";
  }
}

function render() {
  const trace = traces[exampleIndex];
  const current = trace.steps[cycle];
  const isReview = trace.title.startsWith("Schematic review");
  const total = trace.steps.length;

  syncSelectorState();

  const counterEl = get("cycleCounter");
  if (counterEl) counterEl.textContent = (isReview ? "Check " : "Cycle ") + (cycle + 1) + " of " + total;

  const summaryEl = get("cycleSummary");
  if (summaryEl) {
    summaryEl.replaceChildren();
    const lead = document.createElement("span");
    lead.id = "cycleTitle";
    lead.className = "step-lead";
    lead.textContent = current.title;
    const sep = document.createTextNode(" — ");
    const brief = document.createElement("span");
    brief.className = "step-brief";
    brief.textContent = shortSummary(current.detail);
    summaryEl.append(lead, sep, brief);
  } else {
    get("cycleTitle").textContent = (isReview ? "Check " : "Cycle ") + (cycle + 1) + " · " + current.title;
  }

  get("stage").textContent = current.stage;
  get("description").textContent = current.detail;
  get("encoding").textContent = trace.encoding;
  fillCode("program", trace.program.length ? trace.program : ["(System / review trace)"]);
  get("initial").textContent = trace.initial;
  fillCode("signals", current.signals);

  if (get("cycleNumbers").childElementCount !== total) {
    get("cycleNumbers").replaceChildren(...trace.steps.map((_, i) => {
      const button = document.createElement("button");
      button.type = "button";
      button.textContent = i + 1;
      button.onclick = () => { cycle = i; render(); };
      return button;
    }));
  }
  [...get("cycleNumbers").children].forEach((b, i) => b.setAttribute("aria-pressed", String(i === cycle)));
  get("prev").disabled = cycle === 0;
  get("next").disabled = cycle === total - 1;
  get("focus").setAttribute("aria-pressed", String(!full));
  get("full").setAttribute("aria-pressed", String(full));
  draw(current);
}

function select(index, at = 0, mnemonic = "") {
  const validIndex = Number.isInteger(index) && index >= 0 && index < traces.length;
  const safeIndex = validIndex ? index : 0;
  const maxCyc = traces[safeIndex].steps.length - 1;
  const safeCycle = validIndex && Number.isInteger(at) ? Math.max(0, Math.min(maxCyc, at)) : 0;

  exampleIndex = safeIndex;
  cycle = safeCycle;
  if (mnemonic) {
    activeSelector = "instruction";
    activeMnemonic = mnemonic;
  } else {
    activeSelector = "example";
    activeMnemonic = "";
  }

  const instructions = traces[exampleIndex].instructions;
  const chosen = instructions.find(ins => ins.asm.split(" ")[0] === mnemonic) ?? instructions[0];
  if (chosen && typeof showHeader === "function") {
    get("header").value = header(chosen);
    showHeader();
  }
  render();
}

// Populate curated examples selector with clean optgroups & neutral non-conflicting placeholder
const exSelInit = get("examples");
const exPlaceholder = new Option("— Worked examples —", "");
exPlaceholder.disabled = true;
exSelInit.add(exPlaceholder);

const grpCurated = document.createElement("optgroup");
grpCurated.label = "Multi-instruction & system examples";
const grpSingle = document.createElement("optgroup");
grpSingle.label = "Single-instruction worked traces";
const grpReview = document.createElement("optgroup");
grpReview.label = "Schematic review";

traces.forEach((tr, i) => {
  const opt = new Option(tr.title, String(i));
  if (tr.title.startsWith("Schematic review")) grpReview.append(opt);
  else if (tr.program.length > 1 || tr.title.startsWith("Hardware interrupt")) grpCurated.append(opt);
  else grpSingle.append(opt);
});
exSelInit.append(grpCurated, grpSingle, grpReview);

// Populate all 29 ISA instructions into primary "Choose instruction" selector
const lookup = new Map();
traces.forEach((trace, i) => {
  trace.program.forEach(asm => {
    const mnemonic = asm.split(" ")[0];
    if (lookup.has(mnemonic)) return;
    const direct = trace.steps.findIndex(s => s.title === "Decode " + asm);
    const combined = trace.steps.findIndex(s => s.signals.includes("EX1: " + mnemonic));
    lookup.set(mnemonic, [i, Math.max(0, direct, combined)]);
  });
});
get("focusOpcode").add(new Option("Select instruction (29)", ""));
[...lookup.keys()].sort().forEach(op => get("focusOpcode").add(new Option(op, op)));

get("focusOpcode").onchange = event => {
  const val = event.target.value;
  if (!val) {
    activeSelector = "example";
    activeMnemonic = "";
    render();
    return;
  }
  const target = lookup.get(val);
  if (target) select(target[0], target[1], val);
};

get("examples").onchange = event => {
  if (event.target.value === "") return;
  select(parseInt(event.target.value, 10), 0, "");
};

get("prev").onclick = () => { if (cycle > 0) { cycle--; render(); } };
get("next").onclick = () => { if (cycle < traces[exampleIndex].steps.length - 1) { cycle++; render(); } };
get("focus").onclick = () => { full = false; render(); };
get("full").onclick = () => { full = true; render(); };
if (get("zoomIn")) get("zoomIn").onclick = () => zoomBy(0.76);
if (get("zoomOut")) get("zoomOut").onclick = () => zoomBy(1.32);
if (get("resetView")) get("resetView").onclick = () => resetViewToCurrent();

get("reviewLink").onclick = event => {
  event.preventDefault();
  select(traces.length - 1, 0, "");
  get("trace").scrollIntoView({ behavior: "smooth" });
};

// Interactive pointer drag-to-pan and two-finger pinch-zoom on #board
const activePointers = new Map();
let panAnchor = null;
let pinchStart = null;

board.addEventListener("pointerdown", e => {
  if (e.button !== 0 && e.pointerType === "mouse") return;
  board.setPointerCapture(e.pointerId);
  activePointers.set(e.pointerId, { x: e.clientX, y: e.clientY });
  if (activePointers.size === 1) {
    panAnchor = { x: e.clientX, y: e.clientY, view: [...curView] };
    pinchStart = null;
    board.classList.add("dragging");
  } else if (activePointers.size === 2) {
    const pts = [...activePointers.values()];
    pinchStart = {
      dist: Math.hypot(pts[1].x - pts[0].x, pts[1].y - pts[0].y) || 1,
      midX: (pts[0].x + pts[1].x) / 2,
      midY: (pts[0].y + pts[1].y) / 2,
      view: [...curView],
    };
    panAnchor = null;
  }
});

board.addEventListener("pointermove", e => {
  if (!activePointers.has(e.pointerId)) return;
  activePointers.set(e.pointerId, { x: e.clientX, y: e.clientY });
  const rect = sheet.getBoundingClientRect();
  if (rect.width <= 0 || rect.height <= 0) return;

  if (activePointers.size === 1 && panAnchor) {
    const scaleX = panAnchor.view[2] / rect.width;
    const scaleY = panAnchor.view[3] / rect.height;
    const dx = (e.clientX - panAnchor.x) * scaleX;
    const dy = (e.clientY - panAnchor.y) * scaleY;
    curView = clampView(panAnchor.view[0] - dx, panAnchor.view[1] - dy, panAnchor.view[2], panAnchor.view[3]);
    applyViewBox();
  } else if (activePointers.size === 2 && pinchStart) {
    const pts = [...activePointers.values()];
    const dist = Math.hypot(pts[1].x - pts[0].x, pts[1].y - pts[0].y) || 1;
    const factor = pinchStart.dist / dist;
    const [vx, vy, vw, vh] = pinchStart.view;
    const relX = Math.max(0, Math.min(1, (pinchStart.midX - rect.left) / rect.width));
    const relY = Math.max(0, Math.min(1, (pinchStart.midY - rect.top) / rect.height));
    const newW = Math.max(360, Math.min(SCHEMATIC_W, vw * factor));
    const newH = newW * (vh / vw);
    curView = clampView(vx + (vw - newW) * relX, vy + (vh - newH) * relY, newW, newH);
    applyViewBox();
  }
});

function releasePointer(e) {
  activePointers.delete(e.pointerId);
  if (activePointers.size === 0) {
    panAnchor = null;
    pinchStart = null;
    board.classList.remove("dragging");
  }
}
board.addEventListener("pointerup", releasePointer);
board.addEventListener("pointercancel", releasePointer);
board.addEventListener("dblclick", e => zoomBy(0.72, e.clientX, e.clientY));
board.addEventListener("wheel", e => {
  if (!e.ctrlKey && !e.metaKey) return; // Keep normal vertical page scroll unblocked unless zooming with Ctrl/Cmd
  e.preventDefault();
  zoomBy(e.deltaY > 0 ? 1.18 : 0.84, e.clientX, e.clientY);
}, { passive: false });

// Keyboard navigation: Left/Right arrows step cycles; +/-/0 zoom/reset
document.addEventListener("keydown", e => {
  const tag = (e.target && e.target.tagName) || "";
  if (tag === "INPUT" || tag === "TEXTAREA" || tag === "SELECT") return;
  if (e.key === "ArrowRight") {
    if (cycle < traces[exampleIndex].steps.length - 1) { cycle++; render(); }
  } else if (e.key === "ArrowLeft") {
    if (cycle > 0) { cycle--; render(); }
  } else if (e.key === "+" || e.key === "=") {
    zoomBy(0.8);
  } else if (e.key === "-") {
    zoomBy(1.25);
  } else if (e.key === "0") {
    resetViewToCurrent();
  }
});

// Refit SVG viewBox cleanly when either disclosure toggles or viewport resizes (preserving selected cycle!)
["detailsDisclosure", "logicDisclosure"].forEach(id => {
  const el = get(id);
  if (el) el.addEventListener("toggle", () => applyViewBox());
});
window.addEventListener("resize", () => applyViewBox());

// Deep-link initialization: supports ?example=0&cycle=4 (0-based -> visible Cycle 5) and safely handles invalid/NaN values
function parseIntParam(raw, fallback) {
  if (raw === null || raw === "") return fallback;
  if (!/^-?\d+$/.test(raw.trim())) return fallback;
  const n = parseInt(raw, 10);
  return Number.isSafeInteger(n) ? n : fallback;
}

const params = new URLSearchParams(location.search);
if (location.hash === "#review") {
  select(traces.length - 1, 0, "");
} else {
  const opParam = (params.get("op") || "").trim().toUpperCase();
  if (opParam && lookup.has(opParam)) {
    const target = lookup.get(opParam);
    select(target[0], target[1], opParam);
  } else {
    const exParam = parseIntParam(params.get("example"), 0);
    const cycParam = parseIntParam(params.get("cycle"), 0);
    select(exParam, cycParam, "");
  }
}
