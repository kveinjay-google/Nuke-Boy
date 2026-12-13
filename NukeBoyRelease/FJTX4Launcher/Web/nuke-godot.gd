extends SceneTree
var input_path: String
var pointer := Vector2(640, 360)
var sequence := -1
var last_event := -1
var elapsed := 0.0
var joystick := Vector2.ZERO
var joystick_mode := "cursor"
var held := {}
var frames := 0
var ready := false
var status_elapsed := 0.0
var cursor:Node2D
var mouse_mask := 0
var wanted_aspect := "screen"
var wanted_size := Vector2i(1280,720)
var ended := false
var launch_error := ""
var host_volume := 1.0
var host_muted := false
var active_mode := ""
var active_mods:Array=[]
func _initialize():
    input_path = OS.get_environment("NUKE_GODOT_RUNTIME_DIR").path_join("nuke-input.json")
    ProjectSettings.set_setting("input_devices/pointing/emulate_mouse_from_touch", true)
    Input.emulate_mouse_from_touch = true
    call_deferred("boot_game")
func boot_game():
    # Assets is a persistent autoload: loading Main again alone preserves its database.
    # Use the game's own mode selector, which resets session/AI/content/save caches.
    var config=JSON.parse_string(FileAccess.get_file_as_string(input_path.get_base_dir().path_join("nuke-launch.json")))
    var assets=root.get_node_or_null("Assets")
    launch_error=""
    if config is Dictionary:
        host_volume=clampf(float(config.get("volume",1.0)),0.0,1.0)
        host_muted=bool(config.get("muted",false))
    if config is Dictionary and assets and assets.has_method("select_play_mode"):
        # External content must use the real filesystem: res:// directory listing only sees PCK entries.
        var external_root=input_path.get_base_dir().path_join("extracted")
        print("NUKE external root previous=",assets.root," actual=",external_root)
        assets.root=external_root
        var defaults=assets.get_script().new()
        assets.options=defaults.options.duplicate(true)
        defaults.get("_music").free()
        defaults.free()
        assets.load_options()
        launch_error=assets.select_play_mode(str(config.get("mode","original")),str(config.get("name","")),str(config.get("profile","original")))
        if not launch_error.is_empty():
            ended=true
            push_error("NUKE launch configuration: "+launch_error)
            write_status()
            return
        active_mode=str(config.get("mode","original"))
        active_mods=assets.data_context.get("mods",[]).map(func(item):return str(item.get("id","")))
        assets.apply_volume()
        AudioServer.set_bus_volume_linear(0,0.0 if host_muted else host_volume)
        print("NUKE launch mode=",active_mode," mods=",JSON.stringify(assets.data_context.get("mods",[]))," user_dir=",OS.get_user_data_dir())
    var scene_path: String = ProjectSettings.get_setting("application/run/main_scene", "")
    print("NUKE Godot launching scene: ", scene_path)
    var result = OK if current_scene else change_scene_to_file(scene_path)
    print("NUKE Godot scene result: ", result)
    if not root.size_changed.is_connected(resize_game):root.size_changed.connect(resize_game)
    resize_game()
    if cursor: return
    var layer=CanvasLayer.new()
    layer.layer=2000
    root.add_child(layer)
    cursor=Node2D.new()
    cursor.visible=false
    layer.add_child(cursor)
    var points=PackedVector2Array([Vector2(0,0),Vector2(0,25),Vector2(6,19),Vector2(11,30),Vector2(16,28),Vector2(11,17),Vector2(21,17)])
    var fill=Polygon2D.new()
    fill.polygon=points;fill.color=Color(0.06,0.06,0.07)
    cursor.add_child(fill)
    var outline=Line2D.new()
    outline.points=points;outline.closed=true;outline.width=1.6;outline.default_color=Color.WHITE;outline.antialiased=true
    cursor.add_child(outline)
func resize_game():
    root.content_scale_size = wanted_size
    root.content_scale_mode = Window.CONTENT_SCALE_MODE_CANVAS_ITEMS
    root.content_scale_aspect = Window.CONTENT_SCALE_ASPECT_IGNORE if wanted_aspect=="screen" else Window.CONTENT_SCALE_ASPECT_KEEP
func keycode_for(code):
    return {13:KEY_ENTER,27:KEY_ESCAPE,32:KEY_SPACE,9:KEY_TAB,37:KEY_LEFT,38:KEY_UP,39:KEY_RIGHT,40:KEY_DOWN,8:KEY_BACKSPACE}.get(int(code),int(code))
func key_event(code, down):
    var e = InputEventKey.new()
    e.keycode=keycode_for(code)
    e.physical_keycode=e.keycode
    e.pressed=down
    Input.parse_input_event(e)
func pointer_move(delta):
    var old=pointer
    var bounds=root.get_visible_rect().size
    pointer=(pointer+delta).clamp(Vector2.ZERO,bounds-Vector2.ONE)
    var e=InputEventMouseMotion.new()
    if cursor:cursor.visible=true;cursor.position=pointer
    e.position=root.get_final_transform()*pointer;e.global_position=e.position;e.relative=root.get_final_transform().basis_xform(pointer-old)
    e.button_mask=mouse_mask
    Input.parse_input_event(e)
func click_button(button, down):
    var e=InputEventMouseButton.new()
    if button==MOUSE_BUTTON_LEFT:mouse_mask=1 if down else 0
    elif button==MOUSE_BUTTON_RIGHT:mouse_mask=2 if down else 0
    e.button_index=button;e.pressed=down;e.position=root.get_final_transform()*pointer;e.global_position=e.position;e.button_mask=mouse_mask
    Input.parse_input_event(e)
func _process(delta):
    frames+=1
    status_elapsed+=delta
    if status_elapsed>=1.0:
        status_elapsed=0.0
        write_status()
    elapsed+=delta
    if joystick_mode=="cursor" and joystick.length()>0.01: pointer_move(joystick*delta*700)
    if elapsed<0.033:return false
    elapsed=0
    if not FileAccess.file_exists(input_path):return false
    var data=JSON.parse_string(FileAccess.get_file_as_string(input_path))
    if not data is Dictionary or data.get("sequence",-1)==sequence:return false
    sequence=data.sequence
    for event in data.get("events",[]):
        if event.get("id",-1)<=last_event:continue
        last_event=event.id
        match event.get("type",""):
            "quit":quit()
            "end":
                ended=true;joystick=Vector2.ZERO;mouse_mask=0
                for code in held: key_event(code,false)
                held.clear()
                AudioServer.set_bus_mute(0,true)
                if cursor:cursor.visible=false
                unload_current_scene()
                write_status()
            "begin":
                ended=false
                AudioServer.set_bus_mute(0,false)
                call_deferred("boot_game")
            "screenshot":call_deferred("capture_frame")
            "move":pointer_move(Vector2(event.x,event.y))
            "click":
                var b=MOUSE_BUTTON_RIGHT if event.get("right",false) else MOUSE_BUTTON_LEFT
                click_button(b,true);click_button(b,false)
            "key":
                key_event(event.code,event.down)
                held[keycode_for(event.code)]=event.down
            "tap":
                pointer=Vector2(event.x,event.y);click_button(MOUSE_BUTTON_LEFT,true);click_button(MOUSE_BUTTON_LEFT,false)
            "wheel":
                var b=MOUSE_BUTTON_WHEEL_UP if event.steps<0 else MOUSE_BUTTON_WHEEL_DOWN
                for i in range(absi(int(event.steps))):click_button(b,true);click_button(b,false)
            "joystick":
                joystick=Vector2(event.x,event.y);joystick_mode=event.mode
                for entry in [[KEY_LEFT,joystick.x < -0.2],[KEY_RIGHT,joystick.x > 0.2],[KEY_UP,joystick.y < -0.2],[KEY_DOWN,joystick.y > 0.2]]:
                    var pressed=entry[1] and joystick_mode!="cursor"
                    if held.get(entry[0],false)!=pressed:key_event(entry[0],pressed);held[entry[0]]=pressed
            "preferences":
                wanted_aspect=event.get("aspect","screen")
                var dimensions=str(event.get("resolution","native")).split("x")
                if dimensions.size()==2 and dimensions[0].is_valid_int() and dimensions[1].is_valid_int():wanted_size=Vector2i(clampi(int(dimensions[0]),640,1920),clampi(int(dimensions[1]),480,1200))
                resize_game()
                host_muted=bool(event.muted);host_volume=clampf(float(event.volume),0.0,1.0)
                AudioServer.set_bus_volume_linear(0,0.0 if host_muted else host_volume)
                Engine.max_fps=30 if event.get("powerMode","")=="cool" else 60
    return false

func capture_frame():
    await RenderingServer.frame_post_draw
    var image=root.get_texture().get_image()
    if image:image.save_png(input_path.get_base_dir().path_join("nuke-screenshot.png"))

func write_status():
    var path=input_path.get_base_dir().path_join("nuke-status.json")
    var status=FileAccess.open(path+".tmp",FileAccess.WRITE)
    if not status:
        push_error("NUKE status open failed: "+str(FileAccess.get_open_error()))
        return
    var snapshot={"frames":frames,"fps":Engine.get_frames_per_second(),"scene":str(current_scene.scene_file_path) if current_scene else "","ended":ended,"launch_error":launch_error}
    var details=status_details()
    if details is Dictionary:snapshot.merge(details)
    status.store_string(JSON.stringify(snapshot))
    status.close()
    var result=DirAccess.rename_absolute(path+".tmp",path)
    if result!=OK:push_error("NUKE status publish failed: "+str(result))

func status_details()->Dictionary:
    var assets=root.get_node_or_null("Assets")
    var engine_mode=assets.play_mode() if assets and assets.has_method("play_mode") else {}
    var actual_mods=assets.data_context.get("mods",[]).map(func(item):return str(item.get("id",""))) if assets else []
    var play_state={}
    if current_scene and current_scene.get("_screen"):
        var screen=current_scene.get("_screen")
        for property in screen.get_property_list():
            var key=str(property.name)
            if key in ["_can_act","_current_slot","_turn_started","_selected_roll_count"]:play_state[key]=screen.get(key)
            if key=="_log_lines":play_state["recent_events"]=screen.get(key).slice(-4)
    return {"audio":AudioServer.get_driver_name(),"pointer":[pointer.x,pointer.y],"bounds":[root.get_visible_rect().size.x,root.get_visible_rect().size.y],"mode":active_mode,"mods":actual_mods,"engine_mode":engine_mode,"save_dir":OS.get_user_data_dir(),"host_volume":host_volume,"host_muted":host_muted,"play_state":play_state}
