/* Extend the SDK only where its grammar drops terms. The worker returns either
   a complete answer, a rewritten Soulver expression, or nothing. */
function switcharooPhrase(input, locale) {
  if (input.length > 400) return null;
  const original = input.trim();
  if (/^(?:solve\s+)?[\dx+\-*/().^²\s]+=[\dx+\-*/().^²\s]+$/i.test(original) && /x/i.test(original))
    return solvePolynomial(original, locale);
  let s = original;
  let a;
  const reply = (value, kind = 'Calculation', raw = value) =>
    JSON.stringify({ result: { value: String(value), raw: String(raw), kind } });
  const rewrite = query => JSON.stringify({query});
  const invalid = error => JSON.stringify({error});
  const number = (n, unit = '', kind = unit ? 'Unit conversion' : 'Calculation') => {
    if (!Number.isFinite(n)) return invalid('Undefined result');
    const fmt = new Intl.NumberFormat(locale.replace(/_/g, '-').split('@')[0], {maximumFractionDigits:10});
    const v = n !== 0 && (Math.abs(n) < 1e-10 || Math.abs(n) >= 1e16) ? n.toExponential(10) : fmt.format(n);
    return reply(v + unit, kind, Number(n.toPrecision(15)) + unit);
  };
  if ((a = s.match(/^([£€$])\s*([\d.]+)\s+(?:in|to)\s+(cents?|pence|euro cents?)$/i)))
    s = a[2] + ' ' + ({'£':'GBP','€':'EUR','$':'USD'}[a[1]]) + ' in ' + a[3];
  if ((a = s.match(/^([\d.]+)\s*(GBP|pounds?|EUR|euros?|USD|dollars?)\s+(?:in|to)\s+(pence|(?:euro )?cents?)$/i))) {
    const gbp = /^(gbp|pound)/i.test(a[2]), eur = /^(eur)/i.test(a[2]);
    if (gbp === /^pence/i.test(a[3]) && (eur || !/^euro/i.test(a[3])))
      return number(+a[1]*100, gbp?' pence':eur?' euro cents':' cents');
  }
  if ((a = s.match(/^([\d.]+)\s*(pence|(?:euro )?cents?)\s+(?:in|to)\s+(GBP|pounds?|EUR|euros?|USD|dollars?)$/i))) {
    const gbp = /^(gbp|pound)/i.test(a[3]), eur = /^eur/i.test(a[3]);
    if (gbp === /^pence/i.test(a[2]) && (eur || !/^euro/i.test(a[2])))
      return reply((gbp?'£':eur?'€':'$')+(+a[1]/100).toFixed(2),'Unit conversion');
  }
  if ((a = s.match(/^([\d.]+)% (more|less) than (.+)$/i)))
    return rewrite('('+a[3]+') '+(/^more/i.test(a[2])?'+':'-')+a[1]+'%');
  s=s.replace(/^(\d+)\s*ft\s*(\d+(?:\.\d+)?)\s*in\b/i,'$1 feet $2 inches')
    .replace(/^(\d+)\s+factorial$/i,'$1!');
  if (/^time$/i.test(s)) return rewrite('now');
  if (/^how long (until|since) /i.test(s)) return rewrite(s.replace(/^how long/i,'time'));
  if ((a = s.match(/^week\s+(\d{1,2})\s+(?:of\s+)?(\d{4})$/i))) {
    const week = +a[1], year = +a[2], jan = new Date(year,0,4);
    const monday = new Date(year,0,4 - (jan.getDay()+6)%7 + (week-1)*7);
    const offset = d => new Date(year,0,4 - (jan.getDay()+6)%7 + (week-1)*7 + d);
    if (year < 100 || week < 1 || offset(3).getFullYear() !== year) return invalid('Invalid ISO week');
    return reply(new Intl.DateTimeFormat(locale.replace(/_/g,'-'), {month:'short',day:'numeric',year:'numeric'})
      .formatRange(monday, offset(6)), 'Date & time');
  }
  if ((a = s.match(/^(work)?days? (?:left|remaining) (?:in )?(?:this )?(month|year|week)$/i))) {
    const now = new Date(), end = new Date(now);
    if (a[2].toLowerCase() === 'week') end.setDate(now.getDate() + (7-now.getDay())%7);
    else end.setMonth(a[2].toLowerCase() === 'year' ? 12 : now.getMonth()+1, 0);
    let n = 0;
    while (now < end) { now.setDate(now.getDate()+1); if (!a[1] || now.getDay()%6) n++; }
    return number(n, (a[1]?' workday':' day') + (n===1?'':'s'), 'Duration');
  }
  if ((a = s.match(/^(?:from )?(\d{10}|\d{13}) (?:to|until) (\d{10}|\d{13})$/i))) {
    const seconds = x => x.length === 13 ? +x/1000 : +x;
    return rewrite((seconds(a[2])-seconds(a[1])) + ' seconds in timespan');
  }
  if ((a = s.match(/^(-?\d+)\s+(?:as|to|in)\s+base\s*(\d+)$/i))) {
    if (+a[2]<2 || +a[2]>36) return invalid('Use a base from 2 to 36');
    return reply(BigInt(a[1]).toString(+a[2]).toUpperCase(), 'Number base');
  }
  if ((a = s.match(/^(-?\d+(?:\.\d+)?(?:\s*\/\s*\d+)?)\s+(?:as|to|in)\s+(?:an? )?(improper|mixed)(?: fraction)?$/i))) {
    const values = a[1].split('/');
    if (values.length === 2 && !+values[1]) return invalid('Division by zero');
    const f = math.divide(math.fraction(values[0].trim()), math.fraction((values[1] || '1').trim()));
    if (a[2].toLowerCase() === 'mixed') return rewrite('(' + a[1] + ') as fraction');
    return reply((Number(f.s)<0?'-':'') + f.n.toString() + '/' + f.d.toString(), 'Fraction');
  }
  if ((a = s.match(/^(.+?)\s+is what (?:%|percent(?:age)?)\??$/i))) return rewrite('('+a[1]+') as percentage');
  if ((a = s.match(/^([\d.]+)%\s+(increase|decrease|off|tip)(?:\s+(?:from|on|of))?\s+(.+?)(?:\s+split(?: by)?\s+(\d+))?$/i))) {
    if (a[4] && !+a[4]) return invalid('Cannot split by zero');
    const sign = /^(increase|tip)$/i.test(a[2]) ? '+' : '-';
    return rewrite('((' + a[3] + ') ' + sign + ' ' + a[1] + '%)' + (a[4] ? ' / '+a[4] : ''));
  }
  if ((a = s.match(/^([\d.]+)%\s+(?:vat|tax)\s+in\s+(.+)$/i))) return rewrite('('+a[2]+') * '+a[1]+' / (100 + '+a[1]+')');
  if ((a = s.match(/^(.+?) (increased|decreased) by ([\d.]+)%$/i))) return rewrite('('+a[1]+') '+(/^i/i.test(a[2])?'+':'-')+a[3]+'%');
  if ((a = s.match(/^(.+?) split(?: (?:by|among|between))? (\d+)(?: people| ways)?$/i))) return rewrite('('+a[1]+') / '+a[2]);
  if ((a = s.match(/^(?:how long (?:to )?)?(?:transfer|download|upload)\s+(.+)\s+at\s+(.+)$/i)))
    return rewrite('('+a[1]+') / (' + a[2] + ') in timespan');
  if ((a = s.match(/^(-?[\d.]+)\s*°?([cf])\s+(?:in|to)\s*°?([cf])$/i))) {
    const temp = c => c.toLowerCase() === 'c' ? ' celsius' : ' fahrenheit';
    return rewrite(a[1] + temp(a[2]) + ' in' + temp(a[3]));
  }
  if ((a = s.match(/^(\d+)\s*['′]\s*(\d+(?:\.\d+)?)\s*["″]\s+(?:in|to)\s+(.+)$/)))
    return rewrite(a[1]+' ft '+a[2]+' inches in '+a[3]);
  if ((a = s.match(/^(\d+):([0-5]\d)\s*min(?:utes?)?\s*(?:\/|per )\s*(mi(?:le)?|km)\s+(?:in|to)\s+(mph|km\/h|kph)$/i))) {
    const seconds = +a[1]*60 + +a[2], miles = /^mi/i.test(a[3]), mph = /^mph/i.test(a[4]);
    return number(3600 / seconds * (miles === mph ? 1 : miles ? 1.609344 : 1/1.609344), mph?' mph':' km/h');
  }
  if ((a = s.match(/^([a-g])([#b♯♭]?)(-?\d)\s+(?:in|to)\s+(?:hz|hertz)$/i))) {
    const key = 'C D EF G A B'.indexOf(a[1].toUpperCase()) + (/[#♯]/.test(a[2])?1:/[b♭]/.test(a[2])?-1:0);
    return number(440 * 2 ** ((key - 9 + 12*(+a[3]-4))/12), ' Hz');
  }
  if ((a = s.match(/^(-?[\d.]+)\s*(dbm|watts?|w)\s+(?:in|to)\s+(dbm|watts?|w)$/i))) {
    const db = /^db/i.test(a[2]), toDB = /^db/i.test(a[3]);
    return number(db===toDB ? +a[1] : db ? 10**((+a[1]-30)/10) : 10*Math.log10(+a[1])+30, toDB?' dBm':' W');
  }
  if ((a = s.match(/^([\d.]+)\s*(l\/s|gpm)\s+(?:in|to)\s+(l\/s|gpm)$/i))) {
    const gal = /^g/i.test(a[2]), dest = /^g/i.test(a[3]);
    return number(+a[1]*(gal===dest ? 1 : gal ? 3.785411784/60 : 60/3.785411784), dest?' gpm':' L/s');
  }
  if ((a = s.match(/^(-?[\d.]+)\s*(rankine|°r)\s+(?:to|in) (.+)$/i))) return rewrite((+a[1]/1.8)+' kelvin in '+a[3]);
  if ((a = s.match(/^([\d.]+)\s*(fortnights?|chains?|nibbles?|US legal cups?|astronomical units?)\s+(?:to|in)\s+(.+)$/i))) {
    const [factor, unit] = {f:[14,'days'],c:[22,'yards'],n:[4,'bits'],u:[240,'ml'],a:[149597870700,'m']}[a[2][0].toLowerCase()];
    return rewrite((+a[1]*factor)+' '+unit+' in '+a[3]);
  }
  if ((a = s.match(/^([\d.]+)\s*(?:astronomical units?|au)\s*\/\s*(?:speed of light|c)\s+(?:in|to)\s+(.+)$/i)))
    return rewrite((+a[1]*149597870700/299792458)+' seconds in '+a[2]);
  if ((a = s.match(/^(-?[\d.]+) (?:to|rounded to) (?:the )?nearest (tenth|hundredth|thousandth|integer|ten|hundred|thousand)$/i))) {
    const dp = {integer:0,tenth:1,hundredth:2,thousandth:3,ten:-1,hundred:-2,thousand:-3}[a[2].toLowerCase()];
    return number(Math.round(+a[1]*10**dp)/10**dp);
  }
  if ((a = s.match(/^round\(\s*(-?[\d.]+)\s*,\s*(-?\d+)\s*\)$/i))) {
    if (Math.abs(+a[2])>15) return invalid('Use up to 15 digits');
    return number(Math.round(+a[1]*10**+a[2])/10**+a[2]);
  }
  if ((a = s.match(/^(min|max|sum|mean|average)\((.+)\)$/i)) && /[a-z]/i.test(a[2])) {
    const units = a[2].split(',').map(term => {
      let seconds = 0;
      const rest = term.replace(/(\d+(?:\.\d+)?)\s*(hours?|hrs?|h|minutes?|mins?|m|seconds?|secs?|s|days?|d)\b/gi,
        (_,n,u) => {seconds += +n * ({h:3600,m:60,s:1,d:86400}[u[0].toLowerCase()]); return ''});
      return rest.trim() || !term.trim() ? NaN : seconds;
    });
    if (units.every(Number.isFinite)) return rewrite(math[a[1].toLowerCase().replace('average','mean')](units)+' seconds in timespan');
  }
  // Numeric expression trees only. No properties, assignments, indexing, JS
  // source evaluation, imports, runtime callbacks, or user-defined functions.
  const fun = new Set('min max gcd lcm sum mean median std variance mode prod round floor ceil abs sqrt cbrt log log2 log10 pow nthRoot combinations permutations factorial hypot sin cos tan exp mod'.split(' '));
  const compound = /\d\s*(?:kg|g|m|km|N|s|A|J|W|Pa)\s*[*·/]\s*\d+\s*[a-z]|(?:in|to)\s+(?:kg|m|N|J|W|Pa)[*/·]/.test(s);
  if (compound || /^(?:min|max|gcd|lcm|sum|mean|median|std|variance|prod|round|nthRoot|combinations|permutations|factorial|hypot|pow|mod|average)\s*\(/i.test(s) || (/\d!|\)!/.test(s) && /^[\d\s+*/^().!a-z-]+$/i.test(s))) {
    const expr = s.replace(/^average\(/i, 'mean(').replace(/·/g,'*').replace(/\bin\b/,'to');
    try {
      let count = 0;
      const tree = math.parse(expr);
      tree.traverse(node => {
        if (++count>96 || !['OperatorNode','FunctionNode','SymbolNode','ConstantNode','ParenthesisNode'].includes(node.type)) throw Error();
        if (node.type==='FunctionNode' && !fun.has(node.fn.name)) throw Error();
        if (node.type==='SymbolNode' && !fun.has(node.name) && !['pi','e'].includes(node.name) &&
            !(compound && math.Unit.isValuelessUnit(node.name))) throw Error();
        if (node.type==='ConstantNode' && typeof node.value!=='number') throw Error();
        if (node.type==='OperatorNode' && !['+','-','*','/','^','!','to','%'].includes(node.op)) throw Error();
      });
      const value = tree.evaluate();
      if (typeof value==='number') return number(value);
      if (value && value.isUnit) return reply(math.format(value,{precision:12}).replace(/([A-Za-z]) (?=[A-Za-z])/g,'$1·'), 'Unit conversion');
    } catch { return invalid('Check the function or units'); }
  }
  s = s.replace(/^what(?: is|'s)\s+/i,'').replace(/\?$/,'').replace(/\b(times|multiplied by)\b/gi,'*')
    .replace(/\bdivided by\b/gi,'/').replace(/\bto the power of\b/gi,'^')
    .replace(/\bsquared\b/gi,'^2').replace(/\bcubed\b/gi,'^3').replace(/²/g,'^2').replace(/³/g,'^3')
    .replace(/^root of /i,'square root of ').replace(/(\d)\s*([cf])\s+(in|to)\s+(celsius|fahrenheit)$/i,
       (_,n,u,op,v)=>n+(/^f/i.test(u)?' fahrenheit':' celsius')+' '+op+' '+v);
  if (/\d/.test(s)) s = s.replace(/\b(?:won|rupiah|zl)\b/gi, v=>({won:'KRW',rupiah:'IDR',zl:'PLN'}[v.toLowerCase()]));
  return s===original ? null : rewrite(s);
}

// Work on coefficients [constant, x, x²] instead of guessing roots from samples.
function solvePolynomial(source, locale) {
  const add = (a,b,sign=1) => a.map((n,i)=>n + sign*b[i]);
  function multiply(a,b) {
    if (a[2]*b[2] || a[2]*b[1] || a[1]*b[2]) throw Error();
    return [a[0]*b[0], a[1]*b[0]+a[0]*b[1], a[2]*b[0]+a[1]*b[1]+a[0]*b[2]];
  }
  let remaining = 90;
  function poly(n) {
    if (--remaining < 0) throw Error();
    if (n.isParenthesisNode) return poly(n.content);
    if (n.isSymbolNode && n.name === 'x') return [0,1,0];
    if (n.isConstantNode && Number.isFinite(n.value)) return [n.value,0,0];
    if (!n.isOperatorNode) throw Error();
    const [a,b] = n.args.map(poly);
    if (n.op === '-') return b ? add(a,b,-1) : a.map(t=>-t);
    if (n.op === '+') return b ? add(a,b) : a;
    if (n.op === '*') return multiply(a,b);
    if (b && b[1]===0 && b[2]===0) {
      if (n.op === '/' && b[0]!==0) return a.map(t=>t/b[0]);
      if (n.op === '^' && b[0]===2) return multiply(a,a);
      if (n.op === '^' && b[0]===1) return a;
    }
    throw Error();
  }
  try {
    const parts = source.replace(/^solve\s+/i,'').replace(/²/g,'^2').toLowerCase().split('=');
    if (parts.length!==2) return null;
    const [left,right] = parts.map(p => poly(math.parse(p.trim())));
    const [c,b,a] = add(left,right,-1);
    if (a===0 && b===0) return JSON.stringify({error:c===0?'Every real value of x works':'No solution'});
    const d = b*b-4*a*c;
    if (d<0) return JSON.stringify({error:'No real roots'});
    const q = -0.5*(b+(b<0?-1:1)*Math.sqrt(d));
    const roots = a===0 ? [-c/b] : d===0 ? [-b/(2*a)] : [q/a,c/q].sort((x,y)=>x-y);
    if (!roots.every(Number.isFinite)) throw Error();
    const fmt = new Intl.NumberFormat(locale.replace(/_/g,'-'), {maximumFractionDigits:10});
    const values = roots.map(v=>fmt.format(v===0?0:v)).join('  or  ');
    return JSON.stringify({result:{value:'x = '+values, raw:roots.join(', '),kind:'Equation'}});
  } catch { return JSON.stringify({error:'Use a linear or quadratic equation in x'}); }
}
