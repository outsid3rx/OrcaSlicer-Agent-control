#import <AppKit/AppKit.h>
#import <CoreServices/CoreServices.h>
#include <dispatch/dispatch.h>

#include "BambuLinkAssociation.hpp"
#include "GUI_App.hpp"
#include "libslic3r/AppConfig.hpp"

#include <boost/log/trivial.hpp>
#include <string>

namespace Slic3r::GUI {
namespace {

NSString *const scheme = @"bambustudioopen";
constexpr auto config_section = "bambu_link_association";
constexpr auto previous_handler_key = "previous_handler";

NSURL *current_handler()
{
    return [NSWorkspace.sharedWorkspace URLForApplicationToOpenURL:[NSURL URLWithString:@"bambustudioopen://open"]];
}

NSString *bundle_identifier(NSURL *application)
{
    return application ? [NSBundle bundleWithURL:application].bundleIdentifier : nil;
}

bool same_application(NSURL *first, NSURL *second)
{
    return first && second && [first.URLByResolvingSymlinksInPath.path isEqualToString:second.URLByResolvingSymlinksInPath.path];
}

void save_previous_handler(NSString *identifier)
{
    auto &config = *wxGetApp().app_config;
    config.set(config_section, previous_handler_key, identifier ? identifier.UTF8String : "");
    config.save();
}

void forget_previous_handler()
{
    auto &config = *wxGetApp().app_config;
    config.erase(config_section, previous_handler_key);
    config.save();
}

bool clear_handler()
{
    // NSWorkspace can assign another app, but has no operation to remove an
    // explicit assignment. Launch Services accepts an empty ID for that case.
    const OSStatus result = LSSetDefaultHandlerForURLScheme(CFSTR("bambustudioopen"), CFSTR(""));
    return result == noErr;
}

} // namespace

bool can_associate_bambu_links()
{
    return NSBundle.mainBundle.bundleIdentifier.length > 0;
}

bool is_bambu_link_handler()
{
    return same_application(current_handler(), NSBundle.mainBundle.bundleURL);
}

void set_bambu_link_handler(bool enabled, std::function<void(BambuLinkAssociationResult)> completion)
{
    using Result = BambuLinkAssociationResult;
    static bool pending = false;
    if (pending || !can_associate_bambu_links()) {
        completion(Result::Failed);
        return;
    }

    NSURL *const current = current_handler();
    NSURL *const own_bundle = NSBundle.mainBundle.bundleURL;
    NSString *const own_id = NSBundle.mainBundle.bundleIdentifier;
    const bool owns_scheme = same_application(current, own_bundle);
    if (enabled == owns_scheme) {
        completion(Result::Success);
        return;
    }

    NSWorkspace *const workspace = NSWorkspace.sharedWorkspace;
    NSString *const current_id = bundle_identifier(current);
    NSURL *const registered_bundle = enabled ? [workspace URLForApplicationWithBundleIdentifier:own_id] : nil;
    if (enabled && ([current_id isEqualToString:own_id] ||
                    (registered_bundle && !same_application(registered_bundle, own_bundle)))) {
        // Launch Services stores the handler by bundle ID. Switching between
        // two copies with the same ID cannot be made reversible here.
        completion(Result::DifferentOrcaSlicerCopy);
        return;
    }

    const std::string previous = wxGetApp().app_config->get(config_section, previous_handler_key);
    NSString *const previous_id = [NSString stringWithUTF8String:previous.c_str()];
    NSURL *const target = enabled ? own_bundle
        : previous_id.length ? [workspace URLForApplicationWithBundleIdentifier:previous_id] : nil;
    if (!target) {
        const bool ok = clear_handler() && !is_bambu_link_handler();
        if (ok)
            forget_previous_handler();
        completion(ok ? Result::Success : Result::Failed);
        return;
    }

    if (enabled)
        save_previous_handler(current_id);

    pending = true;
    [workspace setDefaultApplicationAtURL:target toOpenURLsWithScheme:scheme completionHandler:^(NSError *error) {
        dispatch_async(dispatch_get_main_queue(), ^{
            pending = false;
            if (!wxTheApp)
                return;
            if (error)
                BOOST_LOG_TRIVIAL(warning) << "Bambu Studio link association: " << error.localizedDescription.UTF8String;

            NSURL *const effective = current_handler();
            if (same_application(effective, target)) {
                if (!enabled)
                    forget_previous_handler();
                completion(Result::Success);
                return;
            }

            NSString *const effective_id = bundle_identifier(effective);
            if (enabled && [effective_id isEqualToString:own_id]) {
                // Reject a change that routed the scheme to another installed
                // copy of OrcaSlicer and restore the old association.
                if (current) {
                    pending = true;
                    [workspace setDefaultApplicationAtURL:current toOpenURLsWithScheme:scheme completionHandler:^(NSError *) {
                        dispatch_async(dispatch_get_main_queue(), ^{
                            pending = false;
                            if (wxTheApp) {
                                if (same_application(current_handler(), current))
                                    forget_previous_handler();
                                completion(Result::DifferentOrcaSlicerCopy);
                            }
                        });
                    }];
                    return;
                }
                if (!clear_handler()) {
                    completion(Result::Failed);
                    return;
                }
            }
            if (enabled)
                forget_previous_handler();
            completion(enabled && [effective_id isEqualToString:own_id] ? Result::DifferentOrcaSlicerCopy : Result::Failed);
        });
    }];
}

} // namespace Slic3r::GUI
