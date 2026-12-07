#pragma once
#include <windows.h>
#include <tlhelp32.h>
#include <winsvc.h>
#include <shellapi.h>
#include <bcrypt.h>
#include <sddl.h>
#include <flutter/encodable_value.h>
#include <array>
#include <string>
#include <vector>
#include <regex>
#include <variant>
#include <cstdint>
#include <cwchar>
#include "engine_pin.h"

class InstallEngine {
  using Value = flutter::EncodableValue;
  using Map = flutter::EncodableMap;
  HANDLE process_ = nullptr;
  HANDLE file_ = INVALID_HANDLE_VALUE;
  std::wstring destination_;
  bool committed_ = false;
  bool removing_ = false;
  bool removal_cleanup_wait_ = false;
  ULONGLONG removal_cleanup_deadline_ = 0;
  std::wstring removal_dir_;
  static std::string Utf8(const std::wstring& s) {
    if(s.empty()) return {};
    int n=WideCharToMultiByte(CP_UTF8,WC_ERR_INVALID_CHARS,s.data(),static_cast<int>(s.size()),nullptr,0,nullptr,nullptr);
    if(n<=0) return {};
    std::string out(static_cast<size_t>(n),'\0');
    if(!WideCharToMultiByte(CP_UTF8,WC_ERR_INVALID_CHARS,s.data(),static_cast<int>(s.size()),out.data(),n,nullptr,nullptr)) return {};
    return out;
  }
  static std::wstring Wide(const std::string& s) {
    if(s.empty()) return {};
    int n=MultiByteToWideChar(CP_UTF8,MB_ERR_INVALID_CHARS,s.data(),static_cast<int>(s.size()),nullptr,0);
    if(n<=0) return {};
    std::wstring out(static_cast<size_t>(n),L'\0');
    if(!MultiByteToWideChar(CP_UTF8,MB_ERR_INVALID_CHARS,s.data(),static_cast<int>(s.size()),out.data(),n)) return {};
    return out;
  }
  static std::wstring Directory() {
    std::vector<wchar_t> b(32768);
    DWORD n=GetModuleFileNameW(nullptr,b.data(),static_cast<DWORD>(b.size()));
    if(!n || n>=b.size()) return {};
    std::wstring p(b.data(),n); auto i=p.find_last_of(L'\\');
    return i==std::wstring::npos ? L"" : p.substr(0,i);
  }
  static bool NormalUser() {
    HANDLE token=nullptr; if(!OpenProcessToken(GetCurrentProcess(),TOKEN_QUERY,&token)) return false;
    TOKEN_ELEVATION elevation{}; DWORD size=0;
    bool ok=GetTokenInformation(token,TokenElevation,&elevation,sizeof(elevation),&size) && !elevation.TokenIsElevated;
    CloseHandle(token); return ok;
  }
  static std::wstring DescribeSecurity(const std::wstring& path, SECURITY_INFORMATION info) {
    DWORD size=0;
    GetFileSecurityW(path.c_str(),info,nullptr,0,&size);
    if(!size || size>1048576) return L"unavailable ("+std::to_wstring(GetLastError())+L")";
    std::vector<BYTE> bytes(size);
    if(!GetFileSecurityW(path.c_str(),info,bytes.data(),size,&size)) return L"unavailable ("+std::to_wstring(GetLastError())+L")";
    LPWSTR text=nullptr;
    if(!ConvertSecurityDescriptorToStringSecurityDescriptorW(bytes.data(),SDDL_REVISION_1,info,&text,nullptr)) return L"unavailable ("+std::to_wstring(GetLastError())+L")";
    std::wstring result(text); LocalFree(text); return result;
  }
  static std::wstring DescribeTokenSid(HANDLE token, TOKEN_INFORMATION_CLASS kind) {
    DWORD size=0; GetTokenInformation(token,kind,nullptr,0,&size);
    if(!size || size>65536) return L"unavailable";
    std::vector<BYTE> bytes(size);
    if(!GetTokenInformation(token,kind,bytes.data(),size,&size)) return L"unavailable";
    PSID sid=kind==TokenUser ? reinterpret_cast<TOKEN_USER*>(bytes.data())->User.Sid : reinterpret_cast<TOKEN_MANDATORY_LABEL*>(bytes.data())->Label.Sid;
    LPWSTR text=nullptr;
    if(!ConvertSidToStringSidW(sid,&text)) return L"unavailable";
    std::wstring result(text); LocalFree(text); return result;
  }
  // Advisory evidence from the original, non-elevated GUI token. OPEN_EXISTING
  // never creates or changes files. This is not an authorization decision.
  // Collected only after a failed elevated install. Neither a positive nor
  // a negative probe authorizes installation. The elevated ACL validator
  // remains the authority for the full security policy.
  static bool DangerousAclGrant(DWORD mask, bool volume_root, DWORD error) {
    constexpr DWORD dangerous = FILE_ADD_FILE | FILE_ADD_SUBDIRECTORY |
        FILE_DELETE_CHILD | DELETE | WRITE_DAC | WRITE_OWNER |
        FILE_WRITE_ATTRIBUTES | FILE_WRITE_EA;
    const DWORD effective = volume_root ? dangerous & ~(FILE_ADD_FILE | FILE_ADD_SUBDIRECTORY) : dangerous;
    return error == ERROR_SUCCESS && (mask & effective) != 0;
  }
  static std::string AclDiagnostic(bool* risk = nullptr) {
    if(risk) *risk = false;
    if(!NormalUser()) return "Read-only ACL report unavailable: non-elevated token required.";
    std::wstring report=L"MoonRoad 1.0.1 | installer ACL diagnostic\r\nAdvisory: current non-elevated GUI token only.\r\n";
    HANDLE token=nullptr;
    if(OpenProcessToken(GetCurrentProcess(),TOKEN_QUERY,&token)) {
      report+=L"User SID: "+DescribeTokenSid(token,TokenUser)+L"\r\nIntegrity SID: "+DescribeTokenSid(token,TokenIntegrityLevel)+L"\r\n";
      CloseHandle(token);
    }
    HKEY cv=nullptr;
    if(RegOpenKeyExW(HKEY_LOCAL_MACHINE,L"SOFTWARE\\Microsoft\\Windows\\CurrentVersion",0,KEY_QUERY_VALUE|KEY_WOW64_64KEY,&cv)!=ERROR_SUCCESS) return Utf8(report+L"Program Files registry path unavailable.\r\n");
    auto path=Trim(RegistryValue(cv,L"ProgramFilesDir"));RegCloseKey(cv);
    if(path.size()<=3 || !std::regex_match(path,std::wregex(LR"(^[A-Za-z]:\\[^\r\n]+$)"))) return Utf8(report+L"Unsupported Program Files path.\r\n");
    struct Right {DWORD mask; const wchar_t* name;};
    const Right rights[]={{FILE_ADD_FILE,L"ADD_FILE"},{FILE_ADD_SUBDIRECTORY,L"ADD_SUBDIRECTORY"},{FILE_DELETE_CHILD,L"DELETE_CHILD"},{DELETE,L"DELETE"},{WRITE_DAC,L"WRITE_DAC"},{WRITE_OWNER,L"WRITE_OWNER"},{FILE_WRITE_ATTRIBUTES,L"WRITE_ATTRIBUTES"},{FILE_WRITE_EA,L"WRITE_EA"}};
    bool observed_risk = false;
    bool incomplete = false;
    for(;;) {
      report+=L"\r\nPath: "+path+L"\r\n";
      DWORD attr=GetFileAttributesW(path.c_str());
      if(attr==INVALID_FILE_ATTRIBUTES || !(attr&FILE_ATTRIBUTE_DIRECTORY) || (attr&FILE_ATTRIBUTE_REPARSE_POINT)) {report+=L"Not a plain readable directory; probes skipped.\r\n";incomplete=true;break;}
      report+=L"Owner/DACL: "+DescribeSecurity(path,OWNER_SECURITY_INFORMATION|DACL_SECURITY_INFORMATION)+L"\r\nLabel: "+DescribeSecurity(path,LABEL_SECURITY_INFORMATION)+L"\r\n";
      for(const auto& right:rights) {
        HANDLE h=CreateFileW(path.c_str(),right.mask,FILE_SHARE_READ|FILE_SHARE_WRITE|FILE_SHARE_DELETE,nullptr,OPEN_EXISTING,FILE_FLAG_BACKUP_SEMANTICS|FILE_FLAG_OPEN_REPARSE_POINT,nullptr);
        DWORD error=h==INVALID_HANDLE_VALUE?GetLastError():ERROR_SUCCESS;
        if(h!=INVALID_HANDLE_VALUE) CloseHandle(h);
        if(DangerousAclGrant(right.mask,path.size()==3,error)) {
          observed_risk=true;
          report+=L"Risk: "+path+L" | "+right.name+L"\r\n";
        } else if(error!=ERROR_SUCCESS && error!=ERROR_ACCESS_DENIED) {
          incomplete=true;
        }
        report+=std::wstring(right.name)+L": "+(error==ERROR_SUCCESS?std::wstring(L"GRANTED"):L"Win32 error "+std::to_wstring(error))+L"\r\n";
      }
      if(path.size()==3)break;
      auto slash=path.find_last_of(L'\\');if(slash==std::wstring::npos || slash<2){incomplete=true;break;}
      path.resize(slash==2?3:slash);
    }
    if(risk) *risk=observed_risk;
    report+=observed_risk ? L"\r\nResult: UNSAFE_PATH_ACCESS_OBSERVED\r\n" :
        L"\r\nResult: NO_POSITIVE_RISK_OBSERVED (not security approval)\r\n";
    if(incomplete) report+=L"Some probes were inconclusive.\r\n";
    return Utf8(report);
  }
  static std::wstring RegistryValue(HKEY key,const wchar_t* name) {
    DWORD bytes=0;
    if(RegGetValueW(key,nullptr,name,RRF_RT_REG_SZ,nullptr,nullptr,&bytes)!=ERROR_SUCCESS || bytes<sizeof(wchar_t) || bytes>65536) return {};
    std::vector<wchar_t> data(bytes/sizeof(wchar_t)+1,0);
    if(RegGetValueW(key,nullptr,name,RRF_RT_REG_SZ,nullptr,data.data(),&bytes)!=ERROR_SUCCESS) return {};
    return data.data();
  }
  static std::wstring Trim(std::wstring v) {while(v.size()>3 && v.back()==L'\\')v.pop_back();return v;}
  static bool Regular(const std::wstring& path) {
    DWORD a=GetFileAttributesW(path.c_str());return a!=INVALID_FILE_ATTRIBUTES && !(a&(FILE_ATTRIBUTE_DIRECTORY|FILE_ATTRIBUTE_REPARSE_POINT));
  }
  static bool VerifyHash(HANDLE f, const std::string& expected = MR_ENGINE_SHA256) {
    BCRYPT_ALG_HANDLE alg=nullptr; BCRYPT_HASH_HANDLE hash=nullptr;
    DWORD len=0,got=0; bool ok=false;
    std::vector<unsigned char> obj;
    std::array<unsigned char,32> digest{}; std::array<unsigned char,65536> buf{};
    do {
      if(BCryptOpenAlgorithmProvider(&alg,BCRYPT_SHA256_ALGORITHM,nullptr,0)<0) break;
      if(BCryptGetProperty(alg,BCRYPT_OBJECT_LENGTH,reinterpret_cast<PUCHAR>(&len),sizeof(len),&got,0)<0 || !len) break;
      obj.resize(len);
      if(BCryptCreateHash(alg,&hash,obj.data(),len,nullptr,0,0)<0) break;
      DWORD read=0; bool read_ok=true;
      for(;;){if(!ReadFile(f,buf.data(),static_cast<DWORD>(buf.size()),&read,nullptr)){read_ok=false;break;} if(!read)break; if(BCryptHashData(hash,buf.data(),read,0)<0){read_ok=false;break;}}
      if(!read_ok || BCryptFinishHash(hash,digest.data(),static_cast<ULONG>(digest.size()),0)<0) break;
      static const char digits[]="0123456789abcdef"; std::string hex;
      for(auto b:digest){hex+=digits[b>>4];hex+=digits[b&15];}
      ok=hex==expected;
    }while(false);
    if(hash)BCryptDestroyHash(hash);if(alg)BCryptCloseAlgorithmProvider(alg,0);
    return ok;
  }
  static Map Failure(DWORD code){return {{Value("started"),Value(false)},{Value("error"),Value(static_cast<int64_t>(code))}};}
  // Read-only UI preflight; the elevated worker remains authoritative.
  // Match both client executable names, including clients hidden in the tray
  // and clients in other sessions. Never open or terminate their processes.
  static DWORD ClientActivity(bool& running) {
    running = false;
    HANDLE snapshot = CreateToolhelp32Snapshot(TH32CS_SNAPPROCESS, 0);
    if(snapshot == INVALID_HANDLE_VALUE) return GetLastError();
    PROCESSENTRY32W entry{};
    entry.dwSize = static_cast<DWORD>(sizeof(entry));
    if(!Process32FirstW(snapshot, &entry)) {
      const DWORD error = GetLastError();
      CloseHandle(snapshot);
      return error ? error : ERROR_INVALID_DATA;
    }
    do {
      if(_wcsicmp(entry.szExeFile,L"MoonRoad.exe")==0 ||
         _wcsicmp(entry.szExeFile,L"NovaLink.exe")==0) {
        running = true;
        CloseHandle(snapshot);
        return ERROR_SUCCESS;
      }
    } while(Process32NextW(snapshot,&entry));
    const DWORD error = GetLastError();
    CloseHandle(snapshot);
    return error == ERROR_NO_MORE_FILES ? ERROR_SUCCESS :
        (error ? error : ERROR_INVALID_DATA);
  }
  void CloseFile(){if(file_!=INVALID_HANDLE_VALUE){CloseHandle(file_);file_=INVALID_HANDLE_VALUE;}}
 public:
  ~InstallEngine(){if(process_)CloseHandle(process_);CloseFile();}
  static Map Installed(){
    HKEY key=nullptr; std::wstring name,version,path;
    auto e=RegOpenKeyExW(HKEY_LOCAL_MACHINE,L"SOFTWARE\\Microsoft\\Windows\\CurrentVersion\\Uninstall\\{E6BD3872-2C9A-4A78-BD3F-467D2F129AB5}_is1",0,KEY_QUERY_VALUE|KEY_WOW64_64KEY,&key);
    if(e==ERROR_SUCCESS){name=RegistryValue(key,L"DisplayName");version=RegistryValue(key,L"DisplayVersion");path=RegistryValue(key,L"InstallLocation");RegCloseKey(key);if(name.empty())name=L"UNKNOWN";}
    else if(e!=ERROR_FILE_NOT_FOUND && e!=ERROR_PATH_NOT_FOUND)name=L"UNKNOWN";
    return {{Value("name"),Value(Utf8(name))},{Value("version"),Value(Utf8(version))},{Value("path"),Value(Utf8(path))}};
  }
  Map Start(HWND hwnd,const Map& m){
    if(process_ || committed_ || !NormalUser()) return Failure(ERROR_ACCESS_DENIED);
    const auto d=m.find(Value("destination")), en=m.find(Value("english")), desk=m.find(Value("desktop")), mode=m.find(Value("mode")), attempt=m.find(Value("attempt"));
    if(d==m.end()||en==m.end()||desk==m.end()||mode==m.end()||attempt==m.end()) return Failure(ERROR_INVALID_PARAMETER);
    auto s=std::get_if<std::string>(&d->second);auto english=std::get_if<bool>(&en->second);auto desktop=std::get_if<bool>(&desk->second);
    auto kind=std::get_if<std::string>(&mode->second);
    const auto attempt_id=std::get_if<std::string>(&attempt->second);
    if(!attempt_id || !std::regex_match(*attempt_id,std::regex("^[0-9a-f]{32}$"))) return Failure(ERROR_INVALID_PARAMETER);
    if(!s||!english||!desktop||!kind||(*kind!="clean"&&*kind!="migration"&&*kind!="update")) return Failure(ERROR_INVALID_PARAMETER);
    auto path=Wide(*s);
    if(path.size()>180 || !std::regex_match(path,std::wregex(LR"(^[A-Za-z]:\\(?:[A-Za-z0-9 _.-]+\\)*MoonRoad$)")))return Failure(ERROR_INVALID_PARAMETER);
    // Do not duplicate the elevated path policy in the unprivileged GUI.
    // The pinned installer validates the protected path before staging.
    auto dir=Directory();if(dir.empty())return Failure(ERROR_PATH_NOT_FOUND);
    auto exe=dir+L"\\MoonRoad-Setup.exe";
    if(!Regular(exe))return Failure(ERROR_FILE_NOT_FOUND);
    file_=CreateFileW(exe.c_str(),GENERIC_READ,FILE_SHARE_READ,nullptr,OPEN_EXISTING,FILE_FLAG_OPEN_REPARSE_POINT,nullptr);
    if(file_==INVALID_HANDLE_VALUE)return Failure(GetLastError());
    BY_HANDLE_FILE_INFORMATION info{};
    if(!GetFileInformationByHandle(file_,&info)||(info.dwFileAttributes&(FILE_ATTRIBUTE_DIRECTORY|FILE_ATTRIBUTE_REPARSE_POINT))||!VerifyHash(file_)){CloseFile();return Failure(ERROR_CRC);}
    std::wstring args=L"/VERYSILENT /SUPPRESSMSGBOXES /NOCANCEL /NORESTART /RESTARTEXITCODE=10 /NOCLOSEAPPLICATIONS /LOG /MR10LOCAL=1 /MRFRONTEND=1 /LANG=";
    args+=*english?L"english":L"russian";args+=L" /MRDESKTOP=";args+=*desktop?L"yes":L"no";args+=L" /MRMODE="+Wide(*kind);args+=L" /MRDEST=\""+path+L"\"";
    args+=L" /MRATTEMPT="+Wide(*attempt_id);
    SHELLEXECUTEINFOW se{};se.cbSize=sizeof(se);se.fMask=SEE_MASK_NOCLOSEPROCESS|SEE_MASK_NOASYNC|SEE_MASK_FLAG_NO_UI;se.hwnd=hwnd;se.lpVerb=L"runas";se.lpFile=exe.c_str();se.lpParameters=args.c_str();se.lpDirectory=dir.c_str();se.nShow=SW_HIDE;
    if(!ShellExecuteExW(&se)){auto e=GetLastError();CloseFile();return Failure(e);}
    if(!se.hProcess){CloseFile();return Failure(ERROR_INVALID_HANDLE);}
    process_=se.hProcess;destination_=path;
    return {{Value("started"),Value(true)}};
  }
  Map StartRemoval(HWND hwnd, bool purge, bool english) {
    if(process_ || removal_cleanup_wait_ || !NormalUser()) return Failure(ERROR_ACCESS_DENIED);
    bool client_running = false;
    const DWORD activity = ClientActivity(client_running);
    if(activity != ERROR_SUCCESS) return Failure(activity);
    if(client_running) {
      auto blocked = Failure(ERROR_BUSY);
      blocked.emplace(Value("clientRunning"), Value(true));
      return blocked;
    }
    HKEY key=nullptr;
    if(RegOpenKeyExW(HKEY_LOCAL_MACHINE,L"SOFTWARE\\Microsoft\\Windows\\CurrentVersion\\Uninstall\\{E6BD3872-2C9A-4A78-BD3F-467D2F129AB5}_is1",0,KEY_QUERY_VALUE|KEY_WOW64_64KEY,&key)!=ERROR_SUCCESS) return Failure(ERROR_FILE_NOT_FOUND);
    auto name=RegistryValue(key,L"DisplayName"), version=RegistryValue(key,L"DisplayVersion"), app=Trim(RegistryValue(key,L"InstallLocation"));
    auto wrapper=RegistryValue(key,L"UninstallString"), exe=RegistryValue(key,L"MoonRoadNativeUninstaller"); auto digest=Utf8(RegistryValue(key,L"MoonRoadNativeUninstallerSha256"));
    RegCloseKey(key);
    HKEY cv=nullptr;
    if(RegOpenKeyExW(HKEY_LOCAL_MACHINE,L"SOFTWARE\\Microsoft\\Windows\\CurrentVersion",0,KEY_QUERY_VALUE|KEY_WOW64_64KEY,&cv)!=ERROR_SUCCESS) return Failure(ERROR_PATH_NOT_FOUND);
    auto pf=Trim(RegistryValue(cv,L"ProgramFilesDir"));RegCloseKey(cv);
    if(name!=L"MoonRoad" || version!=L"1.0.1" || pf.empty() || app.empty() || !std::regex_match(digest,std::regex("^[0-9a-f]{64}$"))) return Failure(ERROR_INVALID_DATA);
    auto prefix=pf+L"\\MoonRoad-System\\Uninstall\\";
    if(exe.size()<=prefix.size() || _wcsnicmp(exe.c_str(),prefix.c_str(),prefix.size())!=0 || !std::regex_match(exe.substr(prefix.size()),std::wregex(LR"(^[0-9a-f]{32}\\unins[0-9]{3}\.exe$)"))) return Failure(ERROR_INVALID_DATA);
    auto dir=exe.substr(0,exe.find_last_of(L'\\'));
    auto broker=dir+L"\\MoonRoad-Uninstall.exe";
    if(wrapper!=L"\""+broker+L"\"" || !Regular(broker) || !Regular(exe)) return Failure(ERROR_INVALID_DATA);
    for(const auto& path : {pf,pf+L"\\MoonRoad-System",pf+L"\\MoonRoad-System\\Uninstall",dir}) {DWORD a=GetFileAttributesW(path.c_str());if(a==INVALID_FILE_ATTRIBUTES || !(a&FILE_ATTRIBUTE_DIRECTORY) || (a&FILE_ATTRIBUTE_REPARSE_POINT)) return Failure(ERROR_ACCESS_DENIED);}
    auto f=CreateFileW(exe.c_str(),GENERIC_READ,FILE_SHARE_READ,nullptr,OPEN_EXISTING,FILE_FLAG_OPEN_REPARSE_POINT,nullptr);
    if(f==INVALID_HANDLE_VALUE)return Failure(GetLastError());
    BY_HANDLE_FILE_INFORMATION fi{};
    if(!GetFileInformationByHandle(f,&fi)||(fi.dwFileAttributes&(FILE_ATTRIBUTE_DIRECTORY|FILE_ATTRIBUTE_REPARSE_POINT))||!VerifyHash(f,digest)){CloseHandle(f);return Failure(ERROR_CRC);}
    std::wstring args=L"--mr-remove ";
    args+=purge?L"yes":L"no";args+=L" ";args+=english?L"english":L"russian";
    SHELLEXECUTEINFOW se{};se.cbSize=sizeof(se);se.fMask=SEE_MASK_NOCLOSEPROCESS|SEE_MASK_NOASYNC|SEE_MASK_FLAG_NO_UI;se.hwnd=hwnd;se.lpVerb=L"runas";se.lpFile=broker.c_str();se.lpParameters=args.c_str();se.lpDirectory=dir.c_str();se.nShow=SW_HIDE;
    BOOL launched=ShellExecuteExW(&se);DWORD err=launched?ERROR_SUCCESS:GetLastError();CloseHandle(f);
    if(!launched)return Failure(err);
    if(!se.hProcess)return Failure(ERROR_INVALID_HANDLE);
    process_=se.hProcess;destination_=app;removing_=true;removal_dir_=dir;return {{Value("started"),Value(true)}};
  }
  static bool Missing(const std::wstring& path) {
    if(GetFileAttributesW(path.c_str())!=INVALID_FILE_ATTRIBUTES)return false;
    auto e=GetLastError();return e==ERROR_FILE_NOT_FOUND||e==ERROR_PATH_NOT_FOUND;
  }
  static bool ServiceAbsent(){
    SC_HANDLE scm=OpenSCManagerW(nullptr,nullptr,SC_MANAGER_CONNECT);if(!scm)return false;
    SC_HANDLE svc=OpenServiceW(scm,L"MoonRoad.Service",SERVICE_QUERY_STATUS);DWORD e=svc?ERROR_SUCCESS:GetLastError();
    if(svc)CloseServiceHandle(svc);CloseServiceHandle(scm);return e==ERROR_SERVICE_DOES_NOT_EXIST;
  }
  Map Poll(){
    if(removal_cleanup_wait_){
      const bool gone=Missing(removal_dir_);
      if(!gone && GetTickCount64()<removal_cleanup_deadline_)return {{Value("running"),Value(true)}};
      removal_cleanup_wait_=false;
      auto reg=Installed();auto name=std::get<std::string>(reg.at(Value("name")));
      const bool verified=gone && name.empty() && Missing(destination_+L"\\MoonRoad.exe") && ServiceAbsent();
      return {{Value("running"),Value(false)},{Value("exitCode"),Value(static_cast<int64_t>(verified?0:1))},{Value("verified"),Value(verified)}};
    }
    if(!process_)return {{Value("running"),Value(false)},{Value("exitCode"),Value(-1)},{Value("verified"),Value(false)}};
    auto wait=WaitForSingleObject(process_,0);
    if(wait==WAIT_TIMEOUT)return {{Value("running"),Value(true)}};
    DWORD code=1;bool exited=wait==WAIT_OBJECT_0 && GetExitCodeProcess(process_,&code);
    CloseHandle(process_);process_=nullptr;CloseFile();
    auto reg=Installed();auto name=std::get<std::string>(reg.at(Value("name")));auto version=std::get<std::string>(reg.at(Value("version")));auto path=Trim(Wide(std::get<std::string>(reg.at(Value("path")))));
    if(removing_){
      removing_=false;bool verified=exited && code==0 && name.empty() && Missing(destination_+L"\\MoonRoad.exe") && ServiceAbsent();
      if(verified && !Missing(removal_dir_)){
        removal_cleanup_wait_=true;removal_cleanup_deadline_=GetTickCount64()+45000;
        return {{Value("running"),Value(true)}};
      }
      return {{Value("running"),Value(false)},{Value("exitCode"),Value(static_cast<int64_t>(exited?code:1))},{Value("verified"),Value(verified)}};
    }
    committed_=exited && code==0 && name=="MoonRoad" && version=="1.0.1" && _wcsicmp(path.c_str(),destination_.c_str())==0 && Regular(destination_+L"\\MoonRoad.exe");
    Map result={{Value("running"),Value(false)},{Value("exitCode"),Value(static_cast<int64_t>(exited?code:1))},{Value("verified"),Value(committed_)}};
    if(exited && !committed_ && (code==7 || code==43)) {
      // A positive probe is advisory; only 43 proves the elevated path guard
      // itself refused. Code 7 has many possible causes.
      result.emplace(Value("diagnostic"),Value(AclDiagnostic()));
      result.emplace(Value("aclRejected"),Value(code==43));
    }
    return result;
  }
  bool Launch(HWND hwnd){
    if(!committed_||!NormalUser())return false;
    auto exe=destination_+L"\\MoonRoad.exe";if(!Regular(exe))return false;
    return reinterpret_cast<INT_PTR>(ShellExecuteW(hwnd,L"open",exe.c_str(),nullptr,destination_.c_str(),SW_SHOWNORMAL))>32;
  }
};
