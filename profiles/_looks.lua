-- What the addon kit asks EllesmereUI for: the font you use, and which look to draw.
local look, E = ...
local FONTS = "Interface\\AddOns\\EllesmereUI\\media\\fonts\\"
if look == "none" then return end       -- EllesmereUI not installed
local shadowFont = CreateFont("EllesmereUIShadowFont")
shadowFont:SetFont("Fonts\\FRIZQT__.TTF", 12, "")
shadowFont:SetShadowColor(0, 0, 0, 1)
shadowFont:SetShadowOffset(1, -1)
EllesmereUI = {
    ELLESMERE_GREEN = { r = 0.047, g = 0.824, b = 0.616 },
    IS_FOREVER = true,
    -- "default": EllesmereUI's own windows use different looks, so there's no single one to match.
    RenderedLook = function() if look == "default" then return false end return look end,
    GetFontPath = function() return FONTS .. "EUI Highway.ttf" end,
    GetFontOutlineFlag = function() return "" end,
    GetFontUseShadow = function() return true end,
    PrimeFontShadow = function(fs, use) if use then fs:SetFontObject(shadowFont) end end,
}
