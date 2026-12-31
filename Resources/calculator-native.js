/* Native worker adapter; accepts JSON data only. No JavaScript from the query is executed. */
const switcharooCalculate = createSwitcharooCalculator(math);
const switcharooGraphFunctions = new Set('sin cos tan asin acos atan sinh cosh tanh abs sqrt cbrt exp log log10 log2 floor ceil round min max pow'.split(' '));
function switcharooGraph(expression, xmin, xmax, parameters, ymin, ymax) {
  try {
    const text = expression.trim().replace(/^y\s*=\s*/, '').replace(/π/g, 'pi').replace(/×/g, '*');
    if (!text) return {points:[]};
    if (text.length > 250) throw Error('Expression is too long');
    const sides = text.split('=');
    const implicit = sides.length===2 && /\by\b|[0-9]y\b/.test(text);
    if (sides.length>1 && !implicit) throw Error('Use y = f(x) or a relation in x and y');
    const tree = math.parse(implicit ? '('+sides[0]+')-('+sides[1]+')' : text); let count = 0;
    tree.traverse(node => {
      if (++count > 70) throw Error('Expression is too long');
      if (!['OperatorNode','FunctionNode','SymbolNode','ConstantNode','ParenthesisNode'].includes(node.type)) throw Error('Use y = f(x)');
      if (node.type === 'FunctionNode' && !switcharooGraphFunctions.has(node.fn.name)) throw Error('Unknown function');
      if (node.type === 'SymbolNode' && !switcharooGraphFunctions.has(node.name) && !['x','pi','e',...(implicit?['y']:[])].includes(node.name) && !Object.hasOwn(parameters,node.name)) throw Error('Unknown graph symbol');
      if (node.type === 'OperatorNode' && node.fn === 'factorial') throw Error('Factorial is not graphed');
    });
    const compiled = tree.compile(), points = [];
    if (implicit) return switcharooContour(compiled, parameters, xmin, xmax, ymin, ymax);
    for (let i = 0; i <= 600; i++) {
      const x = xmin + (xmax - xmin) * i / 600;
      let y; try { y = compiled.evaluate({...parameters,x}); } catch { y = NaN; }
      points.push([x, typeof y === 'number' && Number.isFinite(y) ? y : null]);
    }
    return {points};
  } catch (e) { return {points:[], error:e.message}; }
}
function switcharooNativeCalculate(json) {
  try {
    const request = JSON.parse(json);
    if (request.mode === 'graph') {
      const {xmin,xmax,a} = request;
      if (![xmin,xmax,a].every(Number.isFinite) || xmax <= xmin || xmax-xmin < 1e-6 || xmax-xmin > 1e8) throw Error('Graph range is too large');
      if (!Array.isArray(request.expressions) || request.expressions.length > 6) throw Error('Use up to six expressions');
      const params = {a};
      for (const [key,val] of Object.entries(request.parameters || {})) {
        if (/^[a-df-wz]$/.test(key) && Number.isFinite(val)) params[key]=val;
      }
      const low=request.ymin ?? xmin, high=request.ymax ?? xmax;
      if (!(high>low && Number.isFinite(high-low))) throw Error('Invalid y axis');
      return JSON.stringify({curves:request.expressions.map(text => switcharooGraph(String(text),xmin,xmax,params,low,high))});
    }
    const query = String(request.query || '');
    if (query.length > 400) return JSON.stringify({result:{value:'Expression is too long',raw:'',kind:'Calculation',error:true}});
    return JSON.stringify({result:switcharooCalculate(query, request.now ? {now:new Date(request.now)} : {})});
  } catch { return JSON.stringify({error:'Check expression'}); }
}

// Marching squares with independent segments so separate branches never
// connect across an asymptote. Keep the result bounded for the worker pipe.
function switcharooContour(compiled, parameters, xmin, xmax, ymin, ymax) {
  const n = 88, points = [], scope = {...parameters}, dx=(xmax-xmin)/n, dy=(ymax-ymin)/n;
  let previous;
  for (let j=0;j<=n;j++) {
    const row=[];
    for (let i=0;i<=n;i++) {
      scope.x = xmin+i*dx;
      scope.y = ymin+j*dy;
      const z = compiled.evaluate(scope);
      row.push(Number.isFinite(z) ? z : NaN);
      if (!i || !j) continue;
      const v=[previous[i-1],previous[i],row[i],row[i-1]];
      if (!v.every(Number.isFinite)) continue;
      const edges=[], x=[0,1,1,0], y=[0,0,1,1];
      for(let k=0;k<4;k++) {
        const next=(k+1)%4;
        if((v[k]<0)===(v[next]<0)) continue;
        const f=v[k]/(v[k]-v[next]);
        edges.push([xmin+(i-1+x[k]+(x[next]-x[k])*f)*dx, ymin+(j-1+y[k]+(y[next]-y[k])*f)*dy]);
      }
      for(let k=0;k+1<edges.length;k+=2) points.push(edges[k],edges[k+1],[null,null]);
      if (points.length>7500) throw Error('Zoom in for more detail');
    }
    previous=row;
  }
  return {points};
}
