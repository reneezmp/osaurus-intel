import Foundation
let raw=try JSONDecoder().decode(DesignWorkingDocument.self,from:Data(contentsOf:URL(fileURLWithPath:CommandLine.arguments[1])))
let lib=try raw.resolvingColors()
for p in ThemePresets.all {
  let layer=ThemeGenerator.layer(for:p.preferences,highContrast:false,base:lib)
  var d=raw
  d.primitives=(d.primitives ?? [:]).merging(layer.primitives){$1}
  d.colorAliases=(d.colorAliases ?? [:]).merging(layer.aliases){$1}
  d=try d.resolvingColors()
  for (k,v) in layer.tokens { if var t=d.tokens[k] { for m in ["light","dark"] { if let x=v[m] {t[m]=x} }; d.tokens[k]=t } }
  for k in d.tokens.keys.sorted() where !k.hasPrefix("type.") && !k.hasPrefix("shadow") {
    let t=d.tokens[k]!
    let s={(j:JSONValue)->String in if let a=j.designString {return a}; if let n=j.designNumber {return String(n)}; return "obj"}
    print(p.name,k,s(t.light),s(t.dark),separator:"\t")
  }
}
