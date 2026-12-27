"""Writes ModernThemePresets.swift from the generator's table. Run by generate.sh."""
import collections, sys
T=collections.defaultdict(dict)
for l in open(sys.argv[1]):
    n,k,a,b=l.rstrip('\n').split('\t'); T[n][k]=(a,b)
def hx(v): return '#'+v[1:7].lower() if v.upper().endswith('FF') and len(v)==9 else v.lower()
def over(top,bot):
    t=[int(top[i:i+2],16) for i in (1,3,5,7)]; b=[int(bot[i:i+2],16) for i in (1,3,5)]
    a=t[3]/255; return '#%02x%02x%02x'%tuple(round(x*a+y*(1-a)) for x,y in zip(t,b))
rows=[('11','Osaurus','Osaurus 1.x Light',0),('12','Osaurus','Osaurus 1.x Dark',1),('13','Graphite','Graphite Light',0),('14','Graphite','Graphite Dark',1),
('15','Nord','Nord 1.x Light',0),('16','Nord','Nord 1.x Dark',1),('17','Paper','Paper 1.x',0),('18','Terminal','Terminal 1.x',1)]
M=[('primaryText','text.primary'),('secondaryText','text.secondary'),('tertiaryText','text.tertiary'),('primaryBackground','surface.canvas'),('secondaryBackground','surface.subtle'),('tertiaryBackground','action.secondary.default.background'),('sidebarBackground','surface.sidebar'),('sidebarSelectedBackground','surface.selected'),('accentColor','text.link'),('accentColorLight','text.linkHover'),('primaryBorder','border.default'),('secondaryBorder','border.subtle'),('focusBorder','border.focus'),('successColor','status.success.foreground'),('warningColor','status.warning.foreground'),('errorColor','status.error.foreground'),('infoColor','status.info.foreground'),('cardBackground','surface.raised'),('cardBorder','border.subtle'),('buttonBackground','action.secondary.default.background'),('buttonBorder','border.default'),('inputBackground',None),('inputBorder','border.strong'),('glassTintOverlay',None),('codeBlockBackground','surface.code'),('shadowColor','shadow'),('selectionColor','selection.background'),('cursorColor','cursor'),('placeholderText','text.placeholder'),('actionColor','action.primary.default.background'),('actionTextColor','action.primary.default.foreground')]
o='''//
//  ModernThemePresets.swift
//  osaurus
//
//  Intel only. Upstream 1.x's five themes as extra built-ins, beside Classic's.
//  Every colour is what upstream's theme generator produces (`a7a95ebcb`), so
//  Intel needs neither the generator nor its design library. 1.x themes switch
//  between light and dark by themselves; here each is its own theme.
//  How to regenerate them: docs/INTERFACE_REVAMP_INTEL.md, "1.x themes".
//

import Foundation

extension CustomTheme {
    public static let modernPresets: [CustomTheme] = [
'''
for i,(idn,src,name,d) in enumerate(rows):
    t=T[src]; g=lambda k:t['color.'+k][d]
    o+=f'        modern(\n            "{idn}", "{name}", isDark: {"true" if d else "false"},\n            colors: ThemeColors(\n'
    ls=[]
    for f,k in M:
        if f=='inputBackground': v=hx(g('surface.raised') if d else g('surface.canvas'))
        elif f=='glassTintOverlay': v='#00000030' if d else '#ffffff70'
        else: v=hx(g(k))
        if f=='sidebarSelectedBackground' and len(v)==9: v=over(g(k),g('surface.sidebar'))
        ls.append(f'                {f}: "{v}"')
    r=lambda k:int(float(t['radius.'+k][d]))
    font=t['font.family.ui'][d]
    o+=',\n'.join(ls)+f'),\n            uiFont: "{font}", radii: ({r("medium")}, {r("large")}, {r("bubble")})),\n'
o+='''    ]

    /// `radii`: fields and buttons, cards, message bubbles.
    private static func modern(
        _ number: String, _ name: String, isDark: Bool, colors: ThemeColors, uiFont: String,
        radii: (field: Double, card: Double, bubble: Double)
    ) -> CustomTheme {
        CustomTheme(
            metadata: ThemeMetadata(
                id: UUID(uuidString: "00000000-0000-0000-0000-0000000000\\(number)")!, name: name, version: "1.0",
                author: "Osaurus"),
            colors: colors,
            // Opaque: 1.x only lets the desktop through behind the side panels.
            glass: isDark ? .darkDefaults : .lightDefaults,
            typography: ThemeTypography(primaryFont: uiFont),
            shadows: isDark ? .darkDefaults : .lightDefaults,
            messages: ThemeMessages(
                bubbleCornerRadius: radii.bubble, userBubbleOpacity: 1, assistantBubbleOpacity: 1,
                userBubbleColor: isDark ? colors.primaryBorder : colors.tertiaryBackground,
                assistantBubbleColor: colors.codeBlockBackground, showEdgeLight: false),
            borders: ThemeBorders(cardCornerRadius: radii.card, inputCornerRadius: radii.field, borderOpacity: 0.6),
            isBuiltIn: true, isDark: isDark)
    }
}
'''
for src in T:
    for d,k in((0,'color.action.secondary.default.background'),(1,'color.border.default')): assert T[src]['color.chat.user.background'][d]==T[src][k][d]
    for d in(0,1): assert T[src]['color.chat.assistant.background'][d]==T[src]['color.surface.code'][d]
open(sys.argv[2],'w').write(o)
