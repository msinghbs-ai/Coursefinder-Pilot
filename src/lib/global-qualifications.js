// CF-247 s1799 (COORD-20261207-413): display rules of the global qualifications block (src/GlobalQualifications.jsx), kept apart so
// they can be tested without a browser. They only turn the read's values into words.

export const APPLIES={
  yes:{label:'Applies',tone:'ok'},
  listed:{label:'Listed for some countries',tone:'muted'},
  unconfirmed:{label:'Not yet confirmed for this country',tone:'warn'},
  no:{label:'Not for this country',tone:'off'},
}

/** The minimum as words: the printed grade, else the number with its scale, else "No minimum published" when the provider prints none. */
export function minimumText(r){
  if(r?.min_grade)return String(r.min_grade)
  if(r?.min_value!=null&&r.min_value!=='')return `${Number(r.min_value)}${r?.scale&&r.scale!=='none'?` (${String(r.scale).replace(/_/g,' ')})`:''}`
  return r?.no_printed_minimum?'No minimum published':'Case by case'
}

/** Subject minimums as one short line, e.g. "English 4, Maths 5". */
export function subjectsText(list){
  const items=(Array.isArray(list)?list:[]).map(s=>{
    if(!s||typeof s!=='object')return ''
    const name=s.subject||s.name||'',min=s.min_grade??s.minimum??s.min_value??s.grade??''
    return [name,min].filter(x=>x!==''&&x!=null).join(' ')
  }).filter(Boolean)
  return items.join(', ')
}

/** Rows that apply first, then not yet confirmed, then those for other countries (the read's own order is kept inside each). */
export function groupRows(rows){
  const g={yes:[],listed:[],unconfirmed:[],no:[]}
  for(const r of rows||[])(g[r?.applies]||g.unconfirmed).push(r)
  return g
}

// CF-247 s1860 (S1BUILD-20261208-045; COORD-20261208-472 item 3): the university's own entry statements in the same block.

/** Study levels a scope statement names, as words ("Diploma, Advanced Diploma"). */
export function levelsText(st){
  const l=Array.isArray(st?.level_labels)&&st.level_labels.length?st.level_labels:(Array.isArray(st?.levels)?st.levels:[])
  return l.filter(Boolean).map(String).join(', ')
}

/** The open course's own answer, and the other statements without repeating it. A proposed statement is held: its reasons as words. */
export function splitStatements(data){
  const course=data?.course_statement&&typeof data.course_statement==='object'?data.course_statement:null
  const list=(Array.isArray(data?.statements)?data.statements:[]).filter(s=>s&&(!course||s.id!==course.statement_id))
  return{course,list}
}

/** Why a statement is shown greyed: held (proposed) with its reasons, or its levels do not cover the open course. Empty when it applies. */
export function statementNote(st){
  if(st?.status==='proposed'){
    const held=(Array.isArray(st.held)?st.held:[]).map(h=>typeof h==='string'?h:(h?.rule||h?.reason||'')).filter(Boolean)
    return `Held, not yet active${held.length?`: ${held.join(', ').replace(/_/g,' ')}`:st.status_reason?`: ${st.status_reason}`:''}`
  }
  if(st?.covers_course===false)return 'Does not cover this course\'s study level'
  return ''
}
