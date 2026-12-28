import QtQuick
import qs.Commons
import qs.Commons as Commons

// Names here come from images and other tools, so nothing may be read as markup.
Text {
  textFormat: Text.PlainText
  color: Commons.Color.popups.text
  font.family: Style.font.family
  font.pixelSize: Style.font.body
  elide: Text.ElideRight
  horizontalAlignment: Text.AlignLeft
}
