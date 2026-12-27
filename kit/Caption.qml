import QtQuick
import qs.services

// A section's name over its rows: small and quiet, bold ink in iRiS, where type alone carries the order.
Txt {
    size: Theme.iris ? Theme.body : Theme.small
    strong: !Theme.waffle
    color: Theme.iris ? Theme.ink : Theme.ink3
}
