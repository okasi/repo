// iOS 18 additions to RealityKit: animations made from actions, and skeletal poses.
import Foundation
import RealityKit

// MARK: actions. iOS 16 animates the same change without naming an action.
public protocol EntityAction { associatedtype EventParameterType = Never
  var isReversible: Bool { get }; var isAdditive: Bool { get }; var animatedValueType: (any AnimatableData.Type)? { get } }
public enum ActionEntityResolution: Equatable, Codable { case entityNamed(String) }
public struct FromToByAction<Value: AnimatableData>: EntityAction { public typealias EventParameterType = Never
  public enum TransformMode: Equatable, Codable { case parent, local, scene, relative(to: ActionEntityResolution) }
  public let from: Value?, to: Value?, by: Value?; public var timingFunction: AnimationTimingFunction, isAdditive: Bool
  public var isReversible: Bool { true }; public var animatedValueType: (any AnimatableData.Type)? { Value.self }
  public init(from: Value?, to: Value, timing: AnimationTimingFunction, isAdditive: Bool) { self.from = from; self.to = to; by = nil; timingFunction = timing; self.isAdditive = isAdditive } }
extension FromToByAction where Value == Transform {
  public init(from: Value?, to: Value, mode: TransformMode, timing: AnimationTimingFunction, isAdditive: Bool) { self.init(from: from, to: to, timing: timing, isAdditive: isAdditive) } }

protocol OKMovement { func okAnimation(_ name: String, _ duration: TimeInterval, _ target: BindTarget?) -> any AnimationDefinition }
extension FromToByAction: OKMovement {
  func okAnimation(_ name: String, _ duration: TimeInterval, _ target: BindTarget?) -> any AnimationDefinition {
    FromToByAnimation<Value>(name: name, from: from, to: to, by: by, duration: duration, timing: timingFunction, isAdditive: isAdditive, bindTarget: target) } }
extension AnimationResource {
  public static func makeActionAnimation<A: EntityAction>(for action: A, duration: Double, name: String, bindTarget: BindTarget?, blendLayer: Int32, repeatMode: AnimationRepeatMode, fillMode: AnimationFillMode,
    trimStart: Double?, trimEnd: Double?, trimDuration: Double?, offset: Double, delay: Double, speed: Float) throws -> AnimationResource {
    // Opacity can't be animated here (build.py gives its target the number of the transform's), nor can other actions run. What follows them still comes on time.
    let nothing = BindTarget.parameter("okasikit.nothing"); var target = bindTarget
    if case .transform? = target, action.animatedValueType != Transform.self { target = nothing }
    var a = (action as? any OKMovement)?.okAnimation(name, duration, target) ?? FromToByAnimation<Float>(name: name, from: 0, to: 1, duration: duration, bindTarget: nothing)
    a.blendLayer = blendLayer; a.repeatMode = repeatMode; a.fillMode = fillMode; a.trimStart = trimStart; a.trimEnd = trimEnd; a.trimDuration = trimDuration; a.offset = offset; a.delay = delay; a.speed = speed
    return try .generate(with: a) } }

// MARK: poses. No model has this component on iOS 16, so apps find no pose to change.
public struct SkeletalPose: Identifiable { public var id: String, jointNames: [String], jointTransforms: JointTransforms }
public struct SkeletalPoseSet { var all: [SkeletalPose]
  public var `default`: SkeletalPose? { get { all.first } set { if let v = newValue { if all.isEmpty { all = [v] } else { all[0] = v } } else if !all.isEmpty { all.removeFirst() } } } }
public struct SkeletalPosesComponent: Component { public var poses: SkeletalPoseSet }
