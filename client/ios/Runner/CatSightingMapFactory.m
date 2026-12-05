#import "CatSightingMapFactory.h"
#import <AMapFoundationKit/AMapFoundationKit.h>
#import <MAMapKit/MAMapKit.h>

@interface CatPointAnnotation : MAPointAnnotation
@property(nonatomic, strong) NSNumber *sightingID;
@end
@implementation CatPointAnnotation
@end

@interface CatNativeMap : NSObject <FlutterPlatformView, MAMapViewDelegate>
@end

@implementation CatNativeMap {
  MAMapView *_map;
  FlutterMethodChannel *_events;
  NSArray<CatPointAnnotation *> *_pins;
  BOOL _didFit;
}
- (instancetype)initWithFrame:(CGRect)frame args:(NSDictionary *)args messenger:(NSObject<FlutterBinaryMessenger> *)messenger {
  if ((self = [super init])) {
    _events = [FlutterMethodChannel methodChannelWithName:args[@"events"] binaryMessenger:messenger];
    // 仅在投稿人或浏览者主动同意显示底图后初始化。坐标是公开网格点，不是设备位置。
    [MAMapView updatePrivacyShow:AMapPrivacyShowStatusDidShow privacyInfo:AMapPrivacyInfoStatusDidContain];
    [MAMapView updatePrivacyAgree:AMapPrivacyAgreeStatusDidAgree];
    [AMapServices sharedServices].apiKey = args[@"key"];
    [AMapServices sharedServices].enableHTTPS = YES;
    NSMutableArray *pins = [NSMutableArray array];
    for (NSDictionary *row in args[@"points"]) {
      CLLocationCoordinate2D gps = CLLocationCoordinate2DMake([row[@"lat"] doubleValue] / 1000, [row[@"lon"] doubleValue] / 1000);
      CatPointAnnotation *pin = [[CatPointAnnotation alloc] init];
      pin.coordinate = AMapCoordinateConvert(gps, AMapCoordinateTypeGPS);
      pin.sightingID = row[@"id"];
      pin.title = row[@"title"] ?: [NSString stringWithFormat:@"%@ 条目击", row[@"count"]];
      [pins addObject:pin];
    }
    _pins = [pins copy];
    _map = [[MAMapView alloc] initWithFrame:frame];
    _map.delegate = self;
    _map.showsUserLocation = NO;
    _map.zoomLevel = 16;
    _map.centerCoordinate = _pins.count ? _pins.firstObject.coordinate : CLLocationCoordinate2DMake(41.72732, 123.490978);
    [_map addAnnotations:_pins];
  }
  return self;
}
- (UIView *)view { return _map; }
- (MAAnnotationView *)mapView:(MAMapView *)map viewForAnnotation:(id<MAAnnotation>)annotation {
  if (![annotation isKindOfClass:[CatPointAnnotation class]]) return nil;
  MAPinAnnotationView *view = (MAPinAnnotationView *)[map dequeueReusableAnnotationViewWithIdentifier:@"cat-pin"];
  if (!view) view = [[MAPinAnnotationView alloc] initWithAnnotation:annotation reuseIdentifier:@"cat-pin"];
  view.annotation = annotation;
  view.canShowCallout = NO;
  return view;
}
- (void)mapView:(MAMapView *)map didSelectAnnotationView:(MAAnnotationView *)view {
  if ([view.annotation isKindOfClass:[CatPointAnnotation class]]) {
    [_events invokeMethod:@"select" arguments:((CatPointAnnotation *)view.annotation).sightingID];
    [map deselectAnnotation:view.annotation animated:NO];
  }
}
- (void)mapViewDidFinishLoadingMap:(MAMapView *)map {
  if (!_didFit) {
    _didFit = YES;
    if (_pins.count > 1) [map showAnnotations:_pins edgePadding:UIEdgeInsetsMake(48,40,40,40) animated:NO];
  }
  [_events invokeMethod:@"ready" arguments:[map mapContentApprovalNumber] ?: @""];
}
- (void)mapViewDidFailLoadingMap:(MAMapView *)map withError:(NSError *)error {
  [_events invokeMethod:@"failed" arguments:nil];
}
- (void)dealloc { _map.delegate = nil; }
@end

@implementation CatSightingMapFactory {
  NSObject<FlutterBinaryMessenger> *_messenger;
}
- (instancetype)initWithMessenger:(NSObject<FlutterBinaryMessenger> *)messenger {
  if ((self = [super init])) _messenger = messenger;
  return self;
}
- (NSObject<FlutterMessageCodec> *)createArgsCodec { return [FlutterStandardMessageCodec sharedInstance]; }
- (NSObject<FlutterPlatformView> *)createWithFrame:(CGRect)frame viewIdentifier:(int64_t)viewId arguments:(id)args {
  return [[CatNativeMap alloc] initWithFrame:frame args:args messenger:_messenger];
}
@end
