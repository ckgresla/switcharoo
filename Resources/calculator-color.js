/* CSS conversions and operations. User input is always data, never JavaScript. */
function switcharooColor(query) {
  const rgb = culori.converter("rgb");
  const hsl = culori.converter("hsl");
  const clamp = x => Math.max(0, Math.min(1, x));
  const round = x => Math.round(x * 100) / 100;
  const number = (value, kind) => JSON.stringify({result:{value, raw:value, kind}});
  function parse(input, depth = 0) {
    if (!input || depth > 8) return null;
    let s = input.trim();
    if (s.startsWith("(") && s.endsWith(")")) return parse(s.slice(1,-1), depth+1);
    let m = s.match(/^(.+) at (\d+(?:\.\d+)?)%$/i);
    if (m) {
      const color = parse(m[1], depth+1);
      return color && {...color, alpha:clamp(Number(m[2])/100)};
    }
    m = s.match(/^mix (?:(\d+(?:\.\d+)?)% )?(.+) and (.+)$/i);
    if (m) {
      const a = parse(m[2],depth+1), b = parse(m[3],depth+1);
      if (!a || !b) return null;
      const t = clamp(Number(m[1] || 50)/100);
      return culori.interpolate([b,a],"rgb")(t);
    }
    m = s.match(/^(lighten|darken|saturate|desaturate|invert|complementary) (.+?)(?: by (\d+(?:\.\d+)?)%)?$/i);
    if (m) {
      const color = parse(m[2],depth+1);
      if (!color) return null;
      const c = hsl(color), delta = Number(m[3] || 10)/100;
      switch (m[1].toLowerCase()) {
        case "lighten": return {...c,l:clamp(c.l+delta)};
        case "darken": return {...c,l:clamp(c.l-delta)};
        case "saturate": return {...c,s:clamp(c.s+delta)};
        case "desaturate": return {...c,s:clamp(c.s-delta)};
        case "complementary": return {...c,h:((c.h||0)+180)%360};
        case "invert": {
          const {r,g,b,alpha} = rgb(color);
          return {mode:"rgb",r:1-r,g:1-g,b:1-b,alpha};
        }
      }
    }
    if (/^[0-9a-f]{6}$/i.test(s) && /[a-f]/i.test(s)) s = "#"+s;
    if (/^\d+$/.test(s) || (depth === 0 && !s.startsWith("#") && !s.includes("("))) return null;
    return culori.parse(s);
  }
  const text = query.trim();
  const contrast = text.match(/^contrast (.+) on (.+)$/i);
  if (contrast) {
    const a = parse(contrast[1],1), b = parse(contrast[2],1);
    if (!a || !b) return null;
    const ratio = culori.wcagContrast(a,b);
    return number(ratio.toFixed(1)+":1 "+(ratio>=7?"AAA":ratio>=4.5?"AA":ratio>=3?"AA Large":"Fail"),"Contrast");
  }
  const channel = text.match(/^(hue|saturation|lightness|red|green|blue|alpha|opacity|luminance) of (.+)$/i);
  if (channel) {
    const c = parse(channel[2],1);
    if (!c) return null;
    const {r,g,b,alpha=1} = rgb(c), {h=0,s,l} = hsl(c);
    const values = {hue:round(h)+"°",saturation:round(s*100)+"%",lightness:round(l*100)+"%",
      red:Math.round(r*255),green:Math.round(g*255),blue:Math.round(b*255),
      alpha:round(alpha),opacity:round(alpha*100)+"%",luminance:round(culori.wcagLuminance(c))};
    return number(String(values[channel[1].toLowerCase()]),"Color component");
  }
  const match = text.match(/^(.*?)(?:\s+(?:in|to|as)\s+(hex|hexa|hex with alpha|rgb|rgba|hsl|hsla|hwb|lab|lch|oklab|oklch|hsv|hsb|cmyk|nscolor|uicolor))?$/i);
  if (!match) return null;
  const color = parse(match[1],match[2] ? 1 : 0);
  if (!color) return null;
  const {r,g,b,alpha=1} = rgb(color);
  const max = Math.max(r,g,b);
  const cmyk = [r,g,b].map(v=>max===0 ? 0 : 1-v/max).concat(1-max);
  const native = "red: "+round(r)+", green: "+round(g)+", blue: "+round(b)+", alpha: "+round(alpha);
  const hsv = culori.converter("hsv")(color);
  const formats = {
    hex:alpha < 1 ? culori.formatHex8(color) : culori.formatHex(color),
    hexa:culori.formatHex8(color), rgb:culori.formatRgb(color), hsl:culori.formatHsl(color),
    hsv:"hsv("+round(hsv.h||0)+", "+round(hsv.s*100)+"%, "+round(hsv.v*100)+"%)",
    cmyk:"cmyk("+cmyk.map(x=>round(x*100)+"%").join(", ")+")",
    nscolor:"NSColor("+native+")",uicolor:"UIColor("+native+")"
  };
  for (const mode of ["hwb","lab","lch","oklab","oklch"]) formats[mode] = culori.formatCss(culori.converter(mode)(color));
  const target = (match[2] || "hex").toLowerCase();
  const value = formats[({hsb:"hsv",rgba:"rgb",hsla:"hsl","hex with alpha":"hexa"})[target] || target];
  return JSON.stringify({result:{value,raw:value,kind:"Color",rgba:[r,g,b,alpha],
    formats:Object.entries(formats).map(([name,value])=>({name:name.toUpperCase(),value}))}});
}
