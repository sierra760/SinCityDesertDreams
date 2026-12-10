// SPDX-FileCopyrightText: 2026 Bristlecone Artists LLC
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE and LICENSING.md in the repository root.

// Apple share sheets and the iOS Files document picker.
#include <godot_cpp/classes/ref_counted.hpp>
#include <godot_cpp/core/class_db.hpp>
#include <godot_cpp/godot.hpp>
#include <TargetConditionals.h>
#if TARGET_OS_IPHONE
#import <UIKit/UIKit.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#else
#import <AppKit/AppKit.h>
#endif
using namespace godot;
static bool share_busy = false;
static int share_status = -1;
#if TARGET_OS_IPHONE
static UIViewController *active_presenter() {
    UIWindow *window = nil;
    for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
        if (scene.activationState != UISceneActivationStateForegroundActive || ![scene isKindOfClass:UIWindowScene.class]) continue;
        for (UIWindow *candidate in ((UIWindowScene *)scene).windows) {
            if (candidate.isKeyWindow) { window = candidate; break; }
        }
        if (window) break;
    }
    // Godot templates can use the application delegate window instead of scenes.
    if (!window) {
        id<UIApplicationDelegate> delegate = UIApplication.sharedApplication.delegate;
        if ([delegate respondsToSelector:@selector(window)]) window = delegate.window;
    }
    UIViewController *presenter = window.rootViewController;
    while (presenter.presentedViewController && !presenter.presentedViewController.isBeingDismissed) {
        presenter = presenter.presentedViewController;
    }
    if (!presenter.view.window || presenter.isBeingDismissed || presenter.isBeingPresented || presenter.presentedViewController) return nil;
    return presenter;
}

@interface SCDDDocumentPickerDelegate : NSObject <UIDocumentPickerDelegate, UIAdaptivePresentationControllerDelegate> {
@public
    Callable callback;
}
@end

static SCDDDocumentPickerDelegate *active_picker;

@implementation SCDDDocumentPickerDelegate
- (void)finishWithURL:(NSURL *)source {
    if (active_picker != self) return;
    String path;
    Error error = OK;
    if (source) {
        // Files gives us a temporary import copy. Move it within the sandbox
        // before returning from the delegate. The game removes it after decoding.
        NSFileManager *files = NSFileManager.defaultManager;
        NSURL *folder = [[NSURL fileURLWithPath:NSTemporaryDirectory() isDirectory:YES]
            URLByAppendingPathComponent:[@"scdd-picker-" stringByAppendingString:NSUUID.UUID.UUIDString] isDirectory:YES];
        NSURL *target = [folder URLByAppendingPathComponent:source.lastPathComponent isDirectory:NO];
        if (![files createDirectoryAtURL:folder withIntermediateDirectories:NO attributes:nil error:nil]) {
            error = ERR_FILE_CANT_WRITE;
        } else if (![files moveItemAtURL:source toURL:target error:nil]) {
            [files removeItemAtURL:folder error:nil];
            error = ERR_FILE_CANT_READ;
        } else {
            path = String::utf8(target.fileSystemRepresentation);
        }
        if (error != OK) path = String::utf8(source.lastPathComponent.UTF8String);
    }
    if (callback.is_valid()) callback.call_deferred(path, error);
    active_picker = nil;
}

- (void)documentPicker:(UIDocumentPickerViewController *)controller didPickDocumentsAtURLs:(NSArray<NSURL *> *)urls {
    [self finishWithURL:urls.firstObject];
}

- (void)documentPickerWasCancelled:(UIDocumentPickerViewController *)controller {
    [self finishWithURL:nil];
}

- (void)presentationControllerDidDismiss:(UIPresentationController *)controller {
    [self finishWithURL:nil];
}
@end

class SCDDNativeDocumentPicker : public RefCounted {
    GDCLASS(SCDDNativeDocumentPicker, RefCounted)
protected:
    static void _bind_methods() {
        ClassDB::bind_method(D_METHOD("open_document", "saved_city", "completed"), &SCDDNativeDocumentPicker::open_document);
    }
public:
    Error open_document(bool saved_city, const Callable &completed) {
        if (![NSThread isMainThread]) return ERR_UNAVAILABLE;
        if (active_picker || share_busy) return ERR_BUSY;
        if (!completed.is_valid()) return ERR_INVALID_PARAMETER;
        UIViewController *presenter = active_presenter();
        if (!presenter) return ERR_UNAVAILABLE;

        // Allow extensionless classic cities. The parsers validate the contents.
        UTType *type = saved_city ? [UTType typeWithFilenameExtension:@"sc2d" conformingToType:UTTypeData] : UTTypeData;
        UIDocumentPickerViewController *picker = [[UIDocumentPickerViewController alloc]
            initForOpeningContentTypes:@[type ?: UTTypeData] asCopy:YES];
        active_picker = [[SCDDDocumentPickerDelegate alloc] init];
        active_picker->callback = completed;
        picker.delegate = active_picker;
        picker.presentationController.delegate = active_picker;
        [presenter presentViewController:picker animated:YES completion:nil];
        return OK;
    }
};
#else
@interface SCDDShareDelegate : NSObject <NSSharingServicePickerDelegate, NSSharingServiceDelegate>
@property(nonatomic, strong) NSSharingServicePicker *picker;
@end
static SCDDShareDelegate *share_delegate;
@implementation SCDDShareDelegate
- (void)sharingServicePicker:(NSSharingServicePicker *)picker didChooseSharingService:(NSSharingService *)service {
    if (!service) { share_busy = false; share_status = 0; self.picker = nil; }
}
- (id<NSSharingServiceDelegate>)sharingServicePicker:(NSSharingServicePicker *)picker delegateForSharingService:(NSSharingService *)service { return self; }
- (void)sharingService:(NSSharingService *)service didShareItems:(NSArray *)items { share_busy = false; share_status = 1; self.picker = nil; }
- (void)sharingService:(NSSharingService *)service didFailToShareItems:(NSArray *)items error:(NSError *)error { share_busy = false; share_status = -2; self.picker = nil; }
- (NSWindow *)sharingService:(NSSharingService *)service sourceWindowForShareItems:(NSArray *)items sharingContentScope:(NSSharingContentScope *)scope { return NSApp.mainWindow ?: NSApp.keyWindow; }
@end
#endif
class SCDDNativeShare : public RefCounted {
    GDCLASS(SCDDNativeShare, RefCounted)
protected:
    static void _bind_methods() {
        ClassDB::bind_method(D_METHOD("is_available"), &SCDDNativeShare::is_available);
        ClassDB::bind_method(D_METHOD("is_busy"), &SCDDNativeShare::is_busy);
        ClassDB::bind_method(D_METHOD("completion_status"), &SCDDNativeShare::completion_status);
        ClassDB::bind_method(D_METHOD("share_file", "path", "title", "message"), &SCDDNativeShare::share_file);
    }
public:
    bool is_available() const {
#if TARGET_OS_IPHONE
        return UIApplication.sharedApplication != nil;
#else
        return NSApp != nil;
#endif
    }
    bool is_busy() const { return share_busy; }
    int completion_status() const { return share_status; }
    int share_file(String path, String title, String message) {
        if (![NSThread isMainThread]) return 2; // ERR_UNAVAILABLE
        if (share_busy) return 44; // ERR_BUSY
        NSString *filename = [NSString stringWithUTF8String:path.utf8().get_data()];
        NSString *subject = [NSString stringWithUTF8String:title.utf8().get_data()];
        NSString *body = [NSString stringWithUTF8String:message.utf8().get_data()];
        BOOL directory = NO;
        if (!filename || ![filename.pathExtension.lowercaseString isEqualToString:@"sc2d"] || ![[NSFileManager defaultManager] fileExistsAtPath:filename isDirectory:&directory] || directory) return 31; // ERR_INVALID_PARAMETER
        NSURL *url = [NSURL fileURLWithPath:filename];
#if TARGET_OS_IPHONE
        if (active_picker) return ERR_BUSY;
        UIViewController *presenter = active_presenter();
        if (!presenter) return ERR_UNAVAILABLE;
        UIActivityViewController *sheet = [[UIActivityViewController alloc] initWithActivityItems:@[body,url] applicationActivities:nil];
        [sheet setValue:subject forKey:@"subject"];
        // iPad requires a popover source, including portrait/split-screen windows.
        sheet.popoverPresentationController.sourceView = presenter.view;
        CGRect bounds = presenter.view.bounds;
        sheet.popoverPresentationController.sourceRect = CGRectMake(CGRectGetMidX(bounds),CGRectGetMidY(bounds),1,1);
        sheet.popoverPresentationController.permittedArrowDirections = 0;
        sheet.completionWithItemsHandler = ^(UIActivityType type, BOOL completed, NSArray *returnedItems, NSError *error) {
            share_status = error ? -2 : (completed ? 1 : 0);
            share_busy = false;
        };
        share_status = -1; share_busy = true;
        [presenter presentViewController:sheet animated:YES completion:nil];
#else
        NSWindow *window = NSApp.mainWindow ?: NSApp.keyWindow;
        if (!window.contentView) return 2;
        share_delegate = [[SCDDShareDelegate alloc] init];
        NSSharingServicePicker *picker = [[NSSharingServicePicker alloc] initWithItems:@[body,url]];
        picker.delegate = share_delegate;
        share_delegate.picker = picker;
        share_status = -1; share_busy = true;
        NSView *view = window.contentView;
        [picker showRelativeToRect:NSMakeRect(NSMidX(view.bounds),NSMidY(view.bounds),1,1) ofView:view preferredEdge:NSRectEdgeMinY];
#endif
        return 0;
    }
};
static void initialize_share(ModuleInitializationLevel level) {
    if (level != MODULE_INITIALIZATION_LEVEL_SCENE) return;
    ClassDB::register_class<SCDDNativeShare>();
#if TARGET_OS_IPHONE
    ClassDB::register_class<SCDDNativeDocumentPicker>();
#endif
}
extern "C" GDExtensionBool GDE_EXPORT scdd_share_init(GDExtensionInterfaceGetProcAddress get_proc_address, GDExtensionClassLibraryPtr library, GDExtensionInitialization *initialization) {
    GDExtensionBinding::InitObject init(get_proc_address,library,initialization);
    init.register_initializer(initialize_share);
    init.set_minimum_library_initialization_level(MODULE_INITIALIZATION_LEVEL_SCENE);
    return init.init();
}
