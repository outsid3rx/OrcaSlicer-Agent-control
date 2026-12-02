#pragma once

#include <functional>

namespace Slic3r::GUI {

bool can_associate_bambu_links();
bool is_bambu_link_handler();
enum class BambuLinkAssociationResult { Success, DifferentOrcaSlicerCopy, Failed };
// Completion runs on the GUI thread after the effective system handler is checked.
void set_bambu_link_handler(bool enabled, std::function<void(BambuLinkAssociationResult)> completion);

} // namespace Slic3r::GUI
