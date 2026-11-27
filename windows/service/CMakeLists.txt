# WS-02: SCM lifecycle prototype. No networking, IPC or installation rules.
add_executable(novalink_service service_main.cpp)
set_target_properties(novalink_service PROPERTIES OUTPUT_NAME "NovaLink.Service")
apply_standard_settings(novalink_service)
target_compile_definitions(novalink_service PRIVATE WIN32_LEAN_AND_MEAN NOMINMAX)
target_link_libraries(novalink_service PRIVATE Advapi32)
